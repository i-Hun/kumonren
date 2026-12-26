//// The commands against a stand-in for the hub that answers as the description
//// says. `deploy/compose/cli-smoke.sh` does the same with a real one.

import cli/api
import cli/command
import cli/exit
import cli/follow
import cli/hub
import cli/run
import envoy
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http.{Get, Post}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/string
import mist.{type Connection, type ResponseData}

/// What the hub was asked: method, path, form key or token, and body.
type Asked {
  Asked(method: http.Method, path: String, proof: String, body: String)
}

const cost =
  "\"cost\":{\"settled_micro\":0,\"held_micro\":0},\"models\":[],\"steps\":[]"

fn conversation(turn: String) -> String {
  "{\"session_id\":\"c\",\"agent\":null,\"messages\":[{\"sequence\":1,\"text\":\"Hi\",\"correction_read\":null,\"turn\":{\"turn_id\":\"u1\","
  <> cost
  <> ","
  <> turn
  <> "}}],\"cost\":{\"settled_micro\":0,\"held_micro\":0}}"
}

const done =
  "\"state\":\"done\",\"answer\":\"{\\\"text\\\":\\\"Hello there\\\"}\",\"private_draft\":\"\""

const waiting =
  "\"state\":\"waiting\",\"approval\":{\"id\":\"a1\",\"tool\":\"send\",\"arguments\":\"{}\",\"action_digest\":\"d1\",\"expires_at\":\"t\",\"earlier_outcome_unknown\":false}"

/// A hub whose conversation has one turn in this state.
fn serve(turn: String, asked: Subject(Asked)) -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(request) { answer(request, turn, asked) })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  "http://127.0.0.1:" <> int.to_string(at)
}

fn answer(
  request: Request(Connection),
  turn: String,
  asked: Subject(Asked),
) -> Response(ResponseData) {
  let assert Ok(read) = mist.read_body(request, 10_000)
  let assert Ok(body) = bit_array.to_string(read.body)
  let proof = case request.get_header(request, "x-form-key") {
    Ok(key) -> key
    Error(Nil) ->
      case request.get_header(request, "authorization") {
        Ok(token) -> token
        Error(Nil) -> ""
      }
  }
  process.send(asked, Asked(request.method, request.path, proof, body))
  case request.method, list.reverse(request.path_segments(request)) {
    Get, ["spend", ..] -> reply(401, "{\"error\":\"not_for_keys\"}")
    Get, ["me", ..] -> reply(401, "{\"error\":\"unauthorized\"}")
    Get, ["events", ..] ->
      reply(200, "data: {\"sequence\":1,\"kind\":\"turn.done\"}\n\n")
    Post, ["messages", ..] -> reply(202, "{\"sequence\":1,\"replayed\":false}")
    Post, _ -> reply(200, "{\"state\":\"approved\",\"replayed\":false}")
    _, _ -> reply(200, conversation(turn))
  }
}

fn reply(status: Int, body: String) -> Response(ResponseData) {
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
}

fn received(asked: Subject(Asked)) -> List(Asked) {
  case process.receive(asked, 0) {
    Ok(one) -> [one, ..received(asked)]
    Error(Nil) -> []
  }
}

pub fn a_turn_that_ends_gives_its_answer_test() -> Nil {
  let asked = process.new_subject()
  let at = hub.Hub(serve(done, asked), hub.Bearer("t"))
  let place = command.Place(None, "c")
  assert follow.turn(at, place, follow.AnswerTo(1), command.Text)
    == Ok(exit.Success)
}

pub fn a_turn_that_waits_says_so_test() -> Nil {
  let asked = process.new_subject()
  let at = hub.Hub(serve(waiting, asked), hub.Bearer("t"))
  let place = command.Place(None, "c")
  assert follow.turn(at, place, follow.Latest, command.Json) == Ok(exit.Waiting)
}

/// Both are 401, and only one of them says that nobody is signed in.
pub fn a_key_on_a_route_for_people_is_no_sign_out_test() -> Nil {
  let at = hub.Hub(serve(done, process.new_subject()), hub.Bearer("k"))
  assert hub.call(at, api.Spend, "", [])
    == Error(hub.Denied(401, "not_for_keys"))
  assert hub.call(at, api.Me, "", []) == Error(hub.SignedOut)
}

/// One test, because the environment is that of the whole run.
pub fn commands_send_what_the_api_asks_for_test() -> Nil {
  let asked = process.new_subject()
  envoy.set("KUMONREN_URL", serve(waiting, asked) <> "/")
  envoy.set("KUMONREN_TOKEN", "secret")
  let place = command.Place(None, "c")

  let send =
    command.Send(
      place,
      "Say \"hi\"",
      option.Some("k1"),
      option.None,
      command.NoWait,
      command.Text,
    )
  assert run.run(send) == exit.Success
  let assert [Asked(Post, "/api/v1/sessions/c/messages", proof, body)] =
    received(asked)
  assert proof == "Bearer secret"
  assert body == "{\"text\":\"Say \\\"hi\\\"\"}"

  let approve = command.Decide(place, "a1", "d1", command.Approve, command.Text)
  assert run.run(approve) == exit.Success
  let assert [_, Asked(Post, path, _, body)] = received(asked)
  assert path == "/api/v1/sessions/c/turns/u1/approvals/a1"
  assert body == "{\"decision\":\"approve\",\"action_digest\":\"d1\"}"

  // A card that no turn waits for is not answered.
  let other = command.Decide(place, "a2", "d1", command.Deny, command.Text)
  assert run.run(other) == exit.Refused
  let assert [Asked(Get, ..)] = received(asked)

  assert run.run(command.Stop(place, command.Text)) == exit.Success
  let assert [_, Asked(Post, path, _, "")] = received(asked)
  assert string.ends_with(path, "/turns/u1/stop")

  envoy.unset("KUMONREN_URL")
  envoy.unset("KUMONREN_TOKEN")
}
