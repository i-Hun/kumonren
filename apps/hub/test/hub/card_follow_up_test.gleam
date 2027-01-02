//// What follows from the files and the proposal of a card: their erasure, a
//// run that cannot take the files and a card that cannot be scheduled.

import audit
import files
import gleam/http
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support
import hub/card_files
import hub/context.{type Context, Context}
import hub/erase
import hub/quiet_conversations
import hub/support
import hub/team_board/shared
import hub/team_board_support.{type World} as board
import models
import objects
import people
import sessions
import wisp/simulate

const personal = "/api/v1/board"

fn card(world: World, root: String, more: List(#(String, Json))) -> String {
  let assert #(200, made) =
    board.post(world, root, support.fresh("card"), [
      #("title", json.string("Read the notes")),
      #("model", json.string(world.context.model)),
      ..more
    ])
  board.text(made, ["task", "id"])
}

/// The model answers inside a Markdown fence, as models often do.
fn answering(context: Context, cards: String) -> Context {
  let answer =
    json.object([
      #("content", json.string("```json\n" <> cards <> "\n```")),
      #("tool_calls", json.preprocessed_array([])),
      #("cut", json.bool(False)),
    ])
    |> json.to_string
  let provider =
    models.provider(fn(_) {
      Ok(models.Answer(context.model, answer, 100, 10, 0, 0))
    })
  Context(..context, provider: Some(provider))
}

/// Asks for the proposal of a card of the local user and answers the request id
/// of its saved answer.
fn propose(context: Context, id: String) -> String {
  assert ask(context, personal <> "/" <> id).0 == 200
  let turn =
    shared.digest([
      "person/" <> people.local_user.id,
      id,
      people.local_user.id,
      "idea",
      "Read the notes\n\n",
    ])
  let request = "proposal-" <> turn
  let assert Ok(Some(_)) = context.answers.find(request)
  request
}

fn ask(context: Context, url: String) -> #(Int, String) {
  support.post(url <> "/proposal", support.access_token, "idea", [])
  |> support.send(context, _)
}

const one_card = "{\"cards\":[{\"title\":\"Clear\",\"body\":\"Text\"}]}"

pub fn a_proposal_goes_with_its_conversation_and_is_not_listed_test() -> Nil {
  use world <- board.with_world
  let id = card(world, personal, [])
  let request = propose(answering(world.context, one_card), id)
  // The local user names the conversation after the card.
  let session = "proposal-" <> string.slice(shared.digest([id]), 0, 32)
  let assert #(200, listed) = board.get(world, "/api/v1/sessions")
  assert !string.contains(listed, "proposal-")
  let assert Ok(Nil) =
    erase.conversation(
      world.database,
      sessions.postgres_turns(world.database),
      session,
      by: audit.Installation,
    )
  assert world.context.answers.find(request) == Ok(None)
}

pub fn a_proposal_goes_with_its_person_and_with_retention_test() -> Nil {
  use world <- board.with_world
  let context = answering(world.context, one_card)
  let request = propose(context, card(world, personal, []))
  support.drain(world.context)
  let assert Ok(_) =
    erase.person(
      world.database,
      sessions.postgres_turns(world.database),
      people.local_user.id,
      by: audit.Installation,
    )
  assert world.context.answers.find(request) == Ok(None)
  let request = propose(context, card(world, personal, []))
  let assert Ok(_) =
    quiet_conversations.erase(
      world.database,
      days: 0,
      for_ms: quiet_conversations.run_ms,
    )
  assert world.context.answers.find(request) == Ok(None)
}

pub fn a_person_erased_while_the_model_answers_leaves_no_proposal_test() -> Nil {
  use world <- board.with_world
  let id = card(world, personal, [])
  let provider =
    models.provider(fn(_) {
      let assert Ok(_) =
        erase.person(
          world.database,
          sessions.postgres_turns(world.database),
          people.local_user.id,
          by: audit.Installation,
        )
      let answer =
        json.object([
          #("content", json.string(one_card)),
          #("tool_calls", json.preprocessed_array([])),
          #("cut", json.bool(False)),
        ])
        |> json.to_string
      Ok(models.Answer(world.context.model, answer, 100, 10, 0, 0))
    })
  support.drain(world.context)
  let _ =
    ask(
      Context(..world.context, provider: Some(provider)),
      personal <> "/" <> id,
    )
  let turn =
    shared.digest([
      "person/" <> people.local_user.id,
      id,
      people.local_user.id,
      "idea",
      "Read the notes\n\n",
    ])
  assert world.context.answers.find("proposal-" <> turn) == Ok(None)
}

pub fn a_proposal_with_an_overlong_title_is_unreadable_test() -> Nil {
  use world <- board.with_world
  let url = personal <> "/" <> card(world, personal, [])
  let long = string.repeat("a", 201)
  let context =
    answering(world.context, "{\"cards\":[{\"title\":\"" <> long <> "\"}]}")
  let assert #(409, body) = ask(context, url)
  assert string.contains(body, "unreadable_proposal")
}

pub fn a_run_that_cannot_take_the_files_blocks_the_card_test() -> Nil {
  use world <- board.with_world
  let team = board.board_path(world.team)
  let id = card(world, team, [#("assignee", json.string("agent"))])
  keep(world, id, people.local_user.id, "notes.txt")
  // The content of the file cannot be read.
  let broken =
    board.World(
      ..world,
      context: Context(..world.context, bucket: objects.in_memory()),
    )
  assert board.act(broken, id, "start", board.at(0)).0 != 200
  let assert #(200, body) = board.get(world, team <> "/" <> id)
  assert board.text(body, ["task", "status"]) == "blocked"
  assert board.text(body, ["task", "block", "code"]) == "card_files_not_copied"
}

fn keep(world: World, id: String, person: String, name: String) -> String {
  let assert Ok(file) =
    files.attach(
      world.context.database,
      world.context.bucket,
      session_id: card_files.key(id),
      person_id: person,
      name:,
      content: <<"Kazan":utf8>>,
    )
  file.id
}

fn names(world: World, session: String) -> List(String) {
  let assert Ok(found) = files.list(world.database, session_id: session)
  list.map(found, fn(file) { file.name })
}

/// The copies of the file of this name in conversations, without the card's own.
fn copies(world: World, name: String) -> List(String) {
  let assert Ok(found) = files.ages(world.database, older_than_days: 0)
  list.flat_map(found, fn(age) { names(world, age.session_id) })
  |> list.filter(fn(found) { found == name })
}

pub fn erasing_a_person_takes_the_copies_of_their_card_files_test() -> Nil {
  use world <- board.with_world
  let team = board.board_path(world.team)
  let id = card(world, team, [#("assignee", json.string("agent"))])
  // Both attach the same file.
  let mine = keep(world, id, people.local_user.id, "shared.txt")
  let theirs = keep(world, id, world.bo.id, "shared.txt")
  assert mine != theirs
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  assert copies(world, "shared.txt") == ["shared.txt", "shared.txt"]
  support.drain(world.context)
  let assert Ok(_) =
    erase.person(
      world.database,
      sessions.postgres_turns(world.database),
      world.bo.id,
      by: audit.Installation,
    )
  assert names(world, card_files.key(id)) == ["shared.txt"]
  assert copies(world, "shared.txt") == ["shared.txt"]
}

pub fn a_person_removes_a_file_of_a_card_and_its_copies_test() -> Nil {
  use world <- board.with_world
  let team = board.board_path(world.team)
  let id = card(world, team, [#("assignee", json.string("agent"))])
  let file = keep(world, id, people.local_user.id, "secret.txt")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  assert copies(world, "secret.txt") == ["secret.txt"]
  let remove = fn(path) {
    let request =
      simulate.request(http.Delete, path)
      |> simulate.header("authorization", "Bearer " <> support.access_token)
    support.send(world.context, request).0
  }
  let url = team <> "/" <> id <> "/files/" <> file
  let mark = action_log_support.mark(world.database)
  assert remove(url) == 204
  assert remove(url) == 404
  assert names(world, card_files.key(id)) == []
  assert copies(world, "secret.txt") == []
  // One entry says who did it, and not the name of the file.
  let logged =
    action_log_support.after(world.database, mark)
    |> action_log_support.named("file.removed")
  let who = audit.Person(people.local_user.id)
  assert action_log_support.who(logged)
    == [#("file.removed", who, None, audit.Done)]
  assert action_log_support.targeting(logged, "task/" <> id) == logged
  assert !string.contains(string.inspect(logged), "secret.txt")
  // The members of the team see it in the history of the card.
  let assert #(200, body) = board.get(world, team <> "/" <> id)
  assert string.contains(body, "\"change\":\"file.removed\"")
}

pub fn a_refused_schedule_leaves_no_card_test() -> Nil {
  use world <- board.with_world
  let team = board.board_path(world.team)
  let answer =
    board.post(world, team, support.fresh("card"), [
      #("title", json.string("Never made")),
      #("assignee", json.string(people.local_user.id)),
      #("start_at", json.int(4_000_000_000)),
    ])
  assert answer.0 == 422
  let assert #(200, listed) = board.get(world, team)
  assert !string.contains(listed, "Never made")
}
