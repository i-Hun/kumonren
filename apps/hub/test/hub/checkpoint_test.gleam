//// The checkpoints of a conversation, against a launcher that runs the
//// commands in a directory of this computer.

import agent_checkpoints
import audit
import gleam/bit_array
import gleam/bytes_tree
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context}
import hub/openapi_calls
import hub/support
import mist
import people
import sessions
import shellout

pub type Box {
  /// `home` is the directory of the person, `card` that of every other sandbox.
  Box(context: Context, home: String, card: String, asked: Subject(String))
}

/// A hub whose launcher has its sandboxes in this state.
pub fn with_box(state: String, run: fn(Box) -> Nil) -> Nil {
  use database <- support.with_database
  let name = support.fresh("box")
  let context = support.in_sandbox(support.hub(database, None), name)
  let assert Ok(root) = shellout.command("mktemp", ["-d"], in: ".", opt: [])
  let root = string.trim(root)
  let home = root <> "/own"
  let card = root <> "/card"
  assert sh(root, "mkdir own card").0 == 0
  let place = fn(sandbox) {
    case sandbox == name {
      True -> home
      False -> card
    }
  }
  let asked = process.new_subject()
  let ports = process.new_subject()
  let assert Ok(server) =
    mist.new(launcher(_, place, state, asked))
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, 2000)
  let assert Some(box) = context.sandbox
  let url = "http://127.0.0.1:" <> int.to_string(port)
  let context =
    Context(
      ..context,
      sandbox: Some(context.Sandbox(..box, url:)),
      launcher_token: Some("secret"),
    )
  support.drain(context)
  run(Box(context, home, card, asked))
  process.unlink(server.pid)
  process.send_exit(server.pid)
  let assert Ok(_) = shellout.command("rm", ["-rf", root], in: ".", opt: [])
  Nil
}

fn launcher(
  received: request.Request(mist.Connection),
  place: fn(String) -> String,
  state: String,
  asked: Subject(String),
) -> response.Response(mist.ResponseData) {
  let assert Ok(read) = mist.read_body(received, 200_000)
  let assert Ok(body) = bit_array.to_string(read.body)
  let assert ["v1", "sandboxes", name, ..] = request.path_segments(received)
  let root = "/v1/sandboxes/" <> name
  let token =
    request.get_header(received, "authorization") == Ok("Bearer secret")
  let #(status, reply) = case token, received.method, received.path {
    True, http.Get, path if path == root -> #(
      200,
      json.object([#("state", json.string(state))]),
    )
    True, http.Put, path if path == root -> {
      process.send(asked, "start " <> body)
      #(204, json.object([]))
    }
    True, http.Post, path if path == root <> "/looks" -> {
      process.send(asked, "look")
      let #(code, output) = sh(place(name), support.text_of(body, "command"))
      #(
        200,
        json.object([
          #("exit_code", json.int(code)),
          #("cut", json.bool(False)),
          #("timed_out", json.bool(False)),
          #("output", json.string(output)),
        ]),
      )
    }
    _, _, _ -> #(404, json.object([]))
  }
  response.new(status)
  |> response.set_body(
    mist.Bytes(bytes_tree.from_string(json.to_string(reply))),
  )
}

pub fn sh(home: String, command: String) -> #(Int, String) {
  case shellout.command("bash", ["-c", command], in: home, opt: []) {
    Ok(output) -> #(0, output)
    Error(#(code, output)) -> #(code, output)
  }
}

/// A conversation with one turn that has ended and a checkpoint of it.
pub fn conversation(box: Box, question: String) -> #(String, String) {
  let session = support.fresh("s")
  let turn = running(box.context, session, question)
  ended(box, turn)
  assert sh(box.home, agent_checkpoints.take(turn)).0 == 0
  #(session, turn)
}

pub fn ended(box: Box, turn: String) -> Nil {
  let assert Ok(_) =
    sessions.fail_turn(
      box.context.turns,
      turn_id: turn,
      claim_number: 1,
      code: "done",
    )
  Nil
}

pub fn running(context: Context, session: String, question: String) -> String {
  let assert #(202, _) = support.message(context, session, question)
  let #(_, claimed) = support.claim_until(context, question, 1000)
  support.text_of(claimed, "turn_id")
}

pub fn path(session: String, rest: String) -> String {
  "/api/v1/sessions/" <> session <> "/checkpoints" <> rest
}

pub fn get(context: Context, path: String) -> #(Int, String) {
  support.send(context, openapi_calls.get(path))
}

pub fn restore(
  context: Context,
  session: String,
  id: String,
) -> #(Int, String) {
  let at = path(session, "/" <> id <> "/restore")
  support.send(context, openapi_calls.post(at, "k", []))
}

pub fn listed(body: String) -> List(#(String, String, Bool)) {
  let one = {
    use id <- decode.field("id", decode.string)
    use message <- decode.field("message", decode.string)
    use before_restore <- decode.field("before_restore", decode.bool)
    use time <- decode.field("time", decode.int)
    assert time > 0
    decode.success(#(id, message, before_restore))
  }
  let assert Ok(all) =
    json.parse(body, decode.at(["checkpoints"], decode.list(one)))
  all
}

pub fn a_conversation_lists_the_checkpoints_of_its_own_turns_test() -> Nil {
  use box <- with_box("running")
  let #(session, turn) = conversation(box, "Write " <> support.fresh("file"))
  let #(other, theirs) = conversation(box, "Other " <> support.fresh("file"))
  let assert #(200, body) = get(box.context, path(session, ""))
  let assert [#(id, message, False)] = listed(body)
  assert id == turn
  assert string.starts_with(message, "Write ")
  let assert #(200, body) = get(box.context, path(other, ""))
  let assert [#(id, _, False)] = listed(body)
  assert id == theirs
}

pub fn a_checkpoint_shows_its_diff_and_is_restored_test() -> Nil {
  use box <- with_box("running")
  let written = process.new_subject()
  let context =
    Context(..box.context, record: fn(action: audit.Action) {
      process.send(written, #(action.name, action.target))
      box.context.record(action)
    })
  assert sh(box.home, "printf one > a").0 == 0
  let #(session, turn) = conversation(box, "Change " <> support.fresh("a"))
  assert sh(box.home, "printf two > a").0 == 0

  let assert #(200, body) = get(context, path(session, "/" <> turn))
  let file = {
    use status <- decode.field("status", decode.string)
    use name <- decode.field("path", decode.string)
    decode.success(#(status, name))
  }
  assert json.parse(body, decode.at(["files"], decode.list(file)))
    == Ok([#("changed", "a")])
  let assert Ok(patch) = json.parse(body, decode.at(["patch"], decode.string))
  assert string.contains(patch, "+two")

  let assert #(200, _) = restore(context, session, turn)
  assert sh(box.home, "cat a") == #(0, "one")
  let assert True =
    list.contains(received(written), #("checkpoint.restore", "turn/" <> turn))

  // What was there before is a checkpoint, and it can be restored too.
  let assert #(200, body) = get(context, path(session, ""))
  let assert Ok(#(undo, _, True)) =
    list.find(listed(body), fn(saved) { saved.2 })
  assert string.starts_with(undo, turn <> ".undo-")
  let assert #(200, _) = restore(context, session, undo)
  assert sh(box.home, "cat a") == #(0, "two")
}

pub fn a_checkpoint_of_another_conversation_is_not_found_test() -> Nil {
  use box <- with_box("running")
  let #(session, _) = conversation(box, "Mine " <> support.fresh("a"))
  let #(_, theirs) = conversation(box, "Theirs " <> support.fresh("a"))
  list.each(
    [theirs, theirs <> ".undo-1", theirs <> ".at-1", "unknown", "a;rm", "a..b"],
    fn(id) {
      assert get(box.context, path(session, "/" <> id)).0 == 404
      assert restore(box.context, session, id).0 == 404
    },
  )
  // None of these reached the sandbox.
  assert received(box.asked) == []
}

pub fn a_turn_of_the_person_that_runs_holds_back_a_restore_test() -> Nil {
  use box <- with_box("running")
  let #(session, turn) = conversation(box, "First " <> support.fresh("a"))
  // Another conversation of the person works in the same sandbox.
  let _ = running(box.context, support.fresh("s"), "Busy " <> turn)
  let assert #(409, body) = restore(box.context, session, turn)
  assert support.text_of(body, "error") == "turn_running"
  assert received(box.asked) == []
}

pub fn without_a_launcher_there_is_nothing_to_restore_test() -> Nil {
  use box <- with_box("running")
  let #(session, turn) = conversation(box, "Alone " <> support.fresh("a"))
  let context = Context(..box.context, sandbox: None, launcher_token: None)
  let assert #(409, body) = restore(context, session, turn)
  assert support.text_of(body, "error") == "no_sandbox"
  assert get(context, path(session, "")).0 == 409
}

pub fn a_sandbox_that_does_not_exist_is_not_made_test() -> Nil {
  use box <- with_box("absent")
  let #(session, turn) = conversation(box, "Gone " <> support.fresh("a"))
  let assert #(200, body) = get(box.context, path(session, ""))
  assert listed(body) == []
  assert restore(box.context, session, turn).0 == 404
  assert received(box.asked) == []
}

pub fn a_stopped_sandbox_is_started_test() -> Nil {
  use box <- with_box("stopped")
  let #(session, _) = conversation(box, "Asleep " <> support.fresh("a"))
  let assert #(200, body) = get(box.context, path(session, ""))
  let assert [_] = listed(body)
  // The looks run in it, so it may reach no host.
  assert received(box.asked) == ["start {\"hosts\":[]}", "look"]
}

pub fn a_conversation_with_a_team_has_no_checkpoints_test() -> Nil {
  use box <- with_box("running")
  let context = box.context
  use admin <- company_people.with_administrator(context.database)
  let team =
    company_people.team_of(context.database, admin, people.local_user.id)
  let session = support.fresh("s")
  let assert #(202, _) =
    support.send(
      context,
      openapi_calls.post(
        "/api/v1/teams/" <> team <> "/sessions/" <> session <> "/messages",
        "r-1",
        [#("text", json.string("Hi"))],
      ),
    )
  let at = "/api/v1/teams/" <> team <> "/sessions/" <> session <> "/checkpoints"
  let assert #(200, body) = get(context, at)
  assert listed(body) == []
  assert get(context, at <> "/unknown").0 == 404
  let request = openapi_calls.post(at <> "/unknown/restore", "k", [])
  assert support.send(context, request).0 == 404
  assert received(box.asked) == []
}

fn received(seen: Subject(a)) -> List(a) {
  case process.receive(seen, within: 0) {
    Ok(item) -> [item, ..received(seen)]
    Error(Nil) -> []
  }
}
