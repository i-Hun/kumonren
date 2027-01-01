//// Who may set where scheduled and card output of a team goes, and what is
//// refused.

import audit
import files
import gleam/http.{Get, Post, Put}
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support as log
import hub/card_files
import hub/context.{Context}
import hub/conversation_list_support as public
import hub/support
import hub/team_board_support as board
import hub/thread_destination_support.{type Setup, Said, Uploaded} as chat
import mattermost
import mattermost_rooms as rooms
import people.{type Person}
import wisp/simulate

pub fn nothing_is_allowed_until_an_administrator_adds_it_test() -> Nil {
  use setup <- chat.with_setup
  let team = setup.world.team
  let empty = #(200, "{\"destinations\":[]}")
  assert chat.listed(setup, setup.world.bo, Some(team)) == empty
  let assert #(403, _) = chat.add_as(setup, setup.world.bo, "root1", team)
  assert chat.listed(setup, setup.world.bo, Some(team)) == empty
  let id = chat.destination(setup, "root1")
  let assert #(200, found) = chat.listed(setup, setup.world.bo, Some(team))
  assert string.contains(found, id)
  assert string.contains(found, "\"thread\":\"root1\"")
  let assert #(200, all) = chat.listed(setup, setup.admin, None)
  assert string.contains(all, id)
  let assert #(403, _) = chat.listed(setup, setup.world.bo, None)
  chat.remove(setup, id)
  assert chat.listed(setup, setup.world.bo, Some(team)) == empty
}

pub fn a_refusal_is_in_the_action_log_test() -> Nil {
  use setup <- chat.with_setup
  let bo = setup.world.bo
  let before = log.mark(setup.context.database)
  let denied = #(403, "{\"error\":\"denied\"}")
  assert chat.add_as(setup, bo, "root1", setup.world.team) == denied
  assert chat.listed(setup, bo, None) == denied
  let context = Context(..setup.context, pushed_rooms: [rooms.Telegram])
  let shared_chats = fn(method, body) {
    simulate.request(method, "/")
    |> simulate.json_body(body)
    |> public.call(context, bo, method, "shared-chats", [], _)
  }
  assert shared_chats(Get, json.null()) == denied
  assert shared_chats(Put, json.null()) == denied
  let entries = log.after(setup.context.database, before)
  let entry = fn(name) { #(name, audit.Person(bo.id), None, audit.Denied) }
  assert log.who(log.targeting(entries, "thread_destinations"))
    == [entry("thread_destinations.changed"), entry("thread_destinations.read")]
  assert log.who(log.targeting(entries, "shared_chats"))
    == [entry("shared_chats.read"), entry("shared_chats.changed")]
}

pub fn a_destination_needs_a_listed_room_a_root_and_a_team_test() -> Nil {
  use setup <- chat.with_setup
  let team = setup.world.team
  let add = fn(channel, thread, team) {
    chat.add_in(setup, setup.admin, channel, thread, team).0
  }
  assert add("elsewhere", "root1", team) == 422
  assert add(setup.room, "", team) == 422
  assert add(setup.room, "a:b", team) == 422
  assert add(setup.room, "a b", team) == 422
  assert add(setup.room, string.repeat("r", 65), team) == 422
  assert add(setup.room, "root1", "no-such-team") == 422
}

pub fn a_schedule_takes_only_a_destination_of_its_team_test() -> Nil {
  use setup <- chat.with_setup
  let denied = #(409, "{\"error\":\"destination_denied\"}")
  let prompt = support.fresh("prompt")
  // The team has none yet, and no id is taken on trust.
  assert chat.schedule(setup, prompt, chat.posting(setup, "nope")) == denied
  let id = chat.destination(setup, "root1")
  let invalid = #(422, "{\"error\":\"invalid_destination\"}")
  let team = #("team", json.string(setup.world.team))
  let destination = #("destination", json.string(id))
  let report = #("report", json.string("chat"))
  assert chat.schedule(setup, prompt, [destination, report]) == invalid
  assert chat.schedule(setup, prompt, [team, destination]) == invalid
  assert chat.schedule(setup, prompt, [
      #("conversation", json.string("talk")),
      ..chat.posting(setup, id)
    ])
    == invalid
  let assert #(200, _) = chat.schedule(setup, prompt, chat.posting(setup, id))
  Nil
}

/// A card of the team with a result and two files.
fn card(setup: Setup) -> #(String, String, String) {
  let world = setup.world
  let id = board.added(world, "Call the bank", world.bo.id)
  let assert #(200, _) = board.act_as(world, world.bo, id, "start", board.at(0))
  let assert #(200, _) =
    board.act_as(world, world.bo, id, "finish", [
      #("result", json.string("The bank said yes")),
      ..board.at(1)
    ])
  let attach = fn(name) {
    let assert Ok(file) =
      files.attach(
        setup.context.database,
        setup.context.bucket,
        session_id: card_files.key(id),
        person_id: world.bo.id,
        name:,
        content: <<name:utf8>>,
      )
    file.id
  }
  #(id, attach("chosen.txt"), attach("left-out.txt"))
}

fn post_card(
  setup: Setup,
  person: Person,
  task: String,
  destination: String,
  files: List(String),
) -> #(Int, String) {
  let body =
    simulate.json_body(
      simulate.request(Post, "/"),
      json.object([
        #("destination", json.string(destination)),
        #("files", json.array(files, json.string)),
      ]),
    )
  public.call(
    setup.context,
    person,
    Post,
    "teams/{team}/board/{task}/thread",
    [setup.world.team, task],
    body,
  )
}

pub fn a_card_posts_its_result_and_only_the_chosen_files_test() -> Nil {
  use setup <- chat.with_setup
  let id = chat.destination(setup, "root1")
  let #(task, chosen, _) = card(setup)
  let assert #(200, _) = post_card(setup, setup.world.bo, task, id, [chosen])
  let out = chat.sent(setup)
  let to = chat.address(setup, "root1")
  let assert [Said(a, text, []), Uploaded(b, "chosen.txt"), Said(c, "", files)] =
    out
  assert a == to && b == to && c == to
  assert files == ["chosen.txt"]
  assert string.contains(text, "Call the bank")
  assert string.contains(text, "The bank said yes")
  assert !string.contains(chat.texts(out), "left-out")
}

pub fn a_card_post_with_a_foreign_file_or_destination_sends_nothing_test() -> Nil {
  use setup <- chat.with_setup
  let id = chat.destination(setup, "root1")
  let #(task, chosen, _) = card(setup)
  let #(other_card, _, _) = card(setup)
  let assert Ok(file) =
    files.attach(
      setup.context.database,
      setup.context.bucket,
      session_id: card_files.key(other_card),
      person_id: setup.world.bo.id,
      name: "foreign.txt",
      content: <<"foreign":utf8>>,
    )
  let foreign = file.id
  let bo = setup.world.bo
  let assert #(404, _) = post_card(setup, bo, task, id, [chosen, foreign])
  let denied = #(409, "{\"error\":\"destination_denied\"}")
  assert post_card(setup, bo, task, "not-listed", [chosen]) == denied
  let other = chat.other_team(setup)
  assert post_card(setup, bo, task, other, [chosen]) == denied
  let bare = board.added(setup.world, "No result", bo.id)
  assert post_card(setup, bo, bare, id, [])
    == #(409, "{\"error\":\"no_result\"}")
  assert chat.sent(setup) == []
}

pub fn a_card_post_stops_at_a_revocation_and_reports_a_chat_failure_test() -> Nil {
  use setup <- chat.with_setup
  let id = chat.destination(setup, "root1")
  let #(task, chosen, second) = card(setup)
  let failing = chat.with_chat(setup, fn(_) { Error(mattermost.refused(500)) })
  let assert #(502, _) = post_card(failing, setup.world.bo, task, id, [chosen])
  let assert [Said(..)] = chat.sent(setup)
  let revoking =
    chat.with_chat(setup, fn(out) {
      case out {
        Uploaded(..) -> chat.remove(setup, id)
        Said(..) -> Nil
      }
      Ok(Nil)
    })
  assert post_card(revoking, setup.world.bo, task, id, [chosen, second])
    == #(409, "{\"error\":\"destination_denied\"}")
  let assert [Said(..), Uploaded(_, "chosen.txt")] = chat.sent(setup)
  Nil
}
