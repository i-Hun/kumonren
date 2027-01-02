//// Waiting cards, the history of a card, its files and a proposal for a rough
//// idea, through the router on PostgreSQL.

import audit
import gleam/bit_array
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/json.{type Json}
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleam/time/timestamp
import hub/context.{Context}
import hub/erase
import hub/quiet_conversations
import hub/support
import hub/team_board/due
import hub/team_board_support.{type World} as board
import models
import people
import sessions
import wisp/simulate

const personal = "/api/v1/board"

fn now() -> Int {
  timestamp.to_unix_seconds_and_nanoseconds(timestamp.system_time()).0
}

fn field(body: String, name: String) -> String {
  board.text(body, ["task", name])
}

/// A card for the agent, with the model of the test.
fn add(
  world: World,
  root: String,
  title: String,
  more: List(#(String, Json)),
) -> String {
  let assert #(200, made) =
    board.post(world, root, support.fresh("card"), [
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
      #("model", json.string(world.context.model)),
      ..more
    ])
  field(made, "id")
}

fn status(world: World, url: String) -> String {
  let assert #(200, body) = board.get(world, url)
  field(body, "status")
}

pub fn a_card_does_not_start_before_its_time_test() -> Nil {
  use world <- board.with_world
  let later = [#("start_at", json.int(now() + 3600))]
  let mine = personal <> "/" <> add(world, personal, "Later", later)
  let team = board.board_path(world.team)
  let ours = team <> "/" <> add(world, team, "Later for the team", later)
  due.pass(world.context)
  assert status(world, mine) == "ready"
  assert status(world, ours) == "ready"
  let assert #(200, detail) = board.get(world, mine)
  assert string.contains(detail, "\"start_at\":")
  // The time is moved on the card page; then the card starts.
  let assert #(200, _) =
    board.post(world, mine <> "/actions", support.fresh("sooner"), [
      #("action", json.string("schedule")),
      #("revision", json.int(0)),
      #("start_at", json.int(now() - 1)),
      #("model", json.string(world.context.model)),
    ])
  due.pass(world.context)
  assert status(world, mine) == "running"
}

fn history(body: String) -> List(#(String, String, String)) {
  let entry = {
    use change <- decode.field("change", decode.string)
    use who <- decode.field("who", decode.string)
    use detail <- decode.field("detail", decode.optional(decode.string))
    decode.success(#(change, who, option.unwrap(detail, "")))
  }
  let assert Ok(found) =
    json.parse(body, decode.at(["history"], decode.list(entry)))
  found
}

pub fn the_card_page_says_who_changed_what_test() -> Nil {
  use world <- board.with_world
  let chat = support.claimed(world.context, support.fresh("history"))
  let call = fn(action, fields) {
    let assert #(200, body) =
      support.call(
        world.context,
        chat,
        chat.token,
        "tasks",
        support.fresh("k"),
        [#("action", json.string(action)), ..fields],
      )
    body
  }
  let made =
    call("add", [
      #("title", json.string("Secret words")),
      #("assignee", json.string("draft")),
    ])
  let id = field(made, "id")
  let url = personal <> "/" <> id
  let person = people.local_user.id
  let act = fn(fields) {
    let assert #(200, _) =
      board.post(world, url <> "/actions", support.fresh("act"), fields)
    Nil
  }
  act([
    #("action", json.string("priority")),
    #("priority", json.string("high")),
  ])
  act([
    #("action", json.string("assign")),
    #("assignment", json.int(0)),
    #("assignee", json.string(person)),
  ])
  act([#("action", json.string("start")), #("revision", json.int(0))])
  act([#("action", json.string("cancel"))])
  let assert #(200, detail) = board.get(world, url)
  assert history(detail)
    == [
      #("create", "agent", ""),
      #("priority", person, "high"),
      #("assign", person, person),
      #("claim", person, ""),
      #("cancel", person, ""),
    ]
  board.complete(world, chat, "Done")
}

fn upload(
  world: World,
  card: String,
  name: String,
  content: String,
) -> #(Int, String) {
  simulate.request(http.Post, card <> "/files?name=" <> name)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> simulate.bit_array_body(bit_array.from_string(content))
  |> support.send(world.context, _)
}

pub fn the_files_of_a_card_reach_its_run_and_are_erased_test() -> Nil {
  use world <- board.with_world
  let team = board.board_path(world.team)
  let roots = [personal, team]
  use root <- list.each(roots)
  let assert #(200, made) =
    board.post(world, root, support.fresh("card"), [
      #("title", json.string("Read the notes")),
      #("assignee", json.null()),
      #("model", json.string(world.context.model)),
    ])
  let card = root <> "/" <> field(made, "id")
  let assert #(200, kept) = upload(world, card, "notes.txt", "Kazan")
  let file = support.text_of(kept, "id")
  let assert #(200, listed) = board.get(world, card <> "/files")
  assert string.contains(listed, "notes.txt")
  assert board.get(world, card <> "/files/" <> file) == #(200, "Kazan")
  // Another card and another board do not have it.
  assert board.get(world, team <> "/unknown/files/" <> file).0 == 404
  let assert #(200, _) =
    board.post(world, card <> "/actions", support.fresh("act"), [
      #("action", json.string("assign")),
      #("assignment", json.int(0)),
      #("assignee", json.string("agent")),
      #("model", json.string(world.context.model)),
    ])
  case root == personal {
    True -> due.pass(world.context)
    False -> {
      let assert #(200, _) =
        board.act(world, field(made, "id"), "start", [
          #("model", json.string(world.context.model)),
          ..board.at(0)
        ])
      Nil
    }
  }
  let #(turn, _) = board.engine_takes(world, "Read the notes")
  let assert #(200, seen) =
    support.call(
      world.context,
      turn,
      turn.token,
      "files",
      support.fresh("files"),
      [#("action", json.string("list"))],
    )
  assert string.contains(seen, "notes.txt")
  board.complete(world, turn, "Read")
  // Retention of quiet conversations is not about cards.
  let assert Ok(_) =
    quiet_conversations.erase(
      world.database,
      days: 0,
      for_ms: quiet_conversations.run_ms,
    )
  assert board.get(world, card <> "/files/" <> file) == #(200, "Kazan")
  // Turns other tests left behind would refuse the erasure.
  support.drain(world.context)
  let assert Ok(_) =
    erase.person(
      world.database,
      sessions.postgres_turns(world.database),
      people.local_user.id,
      by: audit.Installation,
    )
  assert board.get(world, card <> "/files/" <> file).0 != 200
}

pub fn the_agent_attaches_and_reads_files_of_a_card_test() -> Nil {
  use world <- board.with_world
  let session = support.fresh("files")
  let chat = support.claimed(world.context, session)
  let send = fn(route, fields) {
    support.call(
      world.context,
      chat,
      chat.token,
      route,
      support.fresh("k"),
      fields,
    )
  }
  let assert #(200, made) =
    send("tasks", [
      #("action", json.string("add")),
      #("title", json.string("Report")),
    ])
  let id = #("task", json.string(field(made, "id")))
  let assert #(200, mine) =
    send("files", [
      #("action", json.string("send")),
      #("name", json.string("out.txt")),
      #("content", json.string("S2F6YW4=")),
    ])
  let assert #(200, _) =
    send("tasks", [
      #("action", json.string("attach")),
      id,
      #("file", json.string(support.text_of(mine, "id"))),
    ])
  let assert #(200, listed) =
    send("tasks", [#("action", json.string("files")), id])
  assert string.contains(listed, "out.txt")
  let assert Ok([first]) =
    json.parse(
      listed,
      decode.at(["files"], decode.list(decode.at(["id"], decode.string))),
    )
  let assert #(200, copied) =
    send("tasks", [
      #("action", json.string("download")),
      id,
      #("file", json.string(first)),
    ])
  assert string.contains(copied, "out.txt")
  board.complete(world, chat, "Done")
}

pub fn a_proposal_changes_nothing_and_is_paid_once_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let provider =
    models.provider(fn(_) {
      process.send(sends, Nil)
      let content =
        "{\"cards\":[{\"title\":\"Count\",\"body\":\"Count the orders\"},{\"title\":\"Report\",\"body\":\"Write it\"}]}"
      Ok(models.Answer(
        world.context.model,
        json.to_string(
          json.object([
            #("content", json.string(content)),
            #("tool_calls", json.preprocessed_array([])),
            #("cut", json.bool(False)),
          ]),
        ),
        100,
        10,
        0,
        0,
      ))
    })
  let world =
    board.World(
      ..world,
      context: Context(..world.context, provider: Some(provider)),
    )
  let team = board.board_path(world.team)
  let roots = [personal, team]
  use root <- list.each(roots)
  let assert #(200, made) =
    board.post(world, root, support.fresh("idea"), [
      #("title", json.string("orders??")),
      #("model", json.string(world.context.model)),
    ])
  let card = root <> "/" <> field(made, "id")
  let assert #(200, before) = board.get(world, root)
  let key = support.fresh("proposal")
  let ask = fn() { board.post(world, card <> "/proposal", key, []) }
  let assert #(200, proposed) = ask()
  assert string.contains(proposed, "Count the orders")
  assert ask() == #(200, proposed)
  assert process.receive(sends, within: 0) == Ok(Nil)
  assert process.receive(sends, within: 0) == Error(Nil)
  assert board.get(world, root) == #(200, before)
}
