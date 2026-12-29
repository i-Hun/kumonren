//// The tool `call_tools` in a turn of the personal agent: the calls come out of
//// a file, the person is asked before any of them, and the answers go to a file.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call, Turn}
import engine/launcher
import engine/personal_script
import engine/turn
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/string

const three_calls =
  "{\"tool\":\"crm/find\",\"arguments\":{\"id\":1}}

{\"tool\":\"crm/find\",\"arguments\":{\"id\":2}}
{\"tool\":\"crm/drop\",\"arguments\":{\"id\":3}}
"

/// Every file holds `content`. What is written goes to `written`, decoded.
fn sandbox(content: String, written: Subject(String)) -> fake_sandbox.Fake {
  let bytes = <<content:utf8>>
  let digest =
    crypto.hash(crypto.Sha256, bytes)
    |> bit_array.base16_encode
    |> string.lowercase
  let seen = process.new_subject()
  use command <- fake_sandbox.start(in: launcher.Running, seen:)
  case
    string.contains(command, "base64 -d"),
    string.contains(command, "sha256sum")
  {
    True, _ -> {
      // set -- 'PATH' 'PLACE ON THE SIDE' 'OFFSET' 'BASE64' 'DIGEST'
      let assert [_, path, _, _, _, _, _, encoded, ..] =
        string.split(command, "'")
      let assert Ok(decoded) = bit_array.base64_decode(encoded)
      let assert Ok(text) = bit_array.to_string(decoded)
      process.send(written, path <> ": " <> text)
      fake_sandbox.printed("")
    }
    _, True ->
      fake_sandbox.printed(
        int.to_string(bit_array.byte_size(bytes)) <> "\n" <> digest <> "  -\n",
      )
    _, _ -> fake_sandbox.printed(bit_array.base64_encode(bytes, True))
  }
}

/// What was written after the look whether the file can be written.
fn saved(written: Subject(String)) -> List(String) {
  fake_sandbox.received(written)
  |> list.filter(fn(entry) { entry != "out.jsonl: " })
}

/// The model asks for the list once and ends the turn. `answer` gets every
/// request about a call.
fn hub(answer: fn(Call) -> fake_hub.Reply) -> fake_hub.Hub {
  hub_that_asks("in.jsonl", False, answer)
}

fn hub_that_asks(
  calls: String,
  in_order: Bool,
  answer: fn(Call) -> fake_hub.Reply,
) -> fake_hub.Hub {
  use action, call <- fake_hub.start
  case action, call.key {
    "model-calls", "model-1" ->
      personal_script.asks_with("call_tools", [
        #("calls", json.string(calls)),
        #("answers", json.string("out.jsonl")),
        #("in_order", json.bool(in_order)),
      ])
    "model-calls", _ -> personal_script.says("finished")
    "send", _ -> answer(call)
    "renew", _ -> personal_script.renewed
    _, _ -> Ok(#(200, "{\"state\":\"done\"}"))
  }
}

fn field(call: Call, name: String) -> String {
  let assert Ok(value) = json.parse(call.body, decode.at([name], decode.string))
  value
}

fn done(content: String) -> fake_hub.Reply {
  let body =
    json.object([
      #("state", json.string("done")),
      #("content", json.string(content)),
    ])
  Ok(#(200, json.to_string(body)))
}

const ready = Ok(#(200, "{\"state\":\"ready\",\"content\":\"\"}"))

const waiting = Ok(#(200, "{\"state\":\"waiting\"}"))

fn run(hub: fake_hub.Hub, fake: fake_sandbox.Fake) -> turn.End {
  turn.run_with(
    hub.send,
    fn(_) { fake.launcher },
    Turn(..personal_script.claimed, tools: ["call_tool", "call_tools"]),
    model_pause_ms: 0,
    stop_limit_ms: 0,
    steer_policy: agent_loop.skip_batches,
    draining: fn() { False },
  )
}

fn sent(hub: fake_hub.Hub, tool: String) -> List(Call) {
  hub.calls()
  |> list.filter(fn(call) { fake_hub.action(call) == "send" })
  |> list.filter(fn(call) { field(call, "tool") == tool })
}

/// What the model hears after the call.
fn told(hub: fake_hub.Hub) -> String {
  let assert Ok(call) =
    hub.calls()
    |> list.filter(fn(call) { fake_hub.action(call) == "model-calls" })
    |> list.last
  field(call, "input")
}

pub fn the_calls_of_a_file_are_made_after_one_question_test() -> Nil {
  let written = process.new_subject()
  let fake = sandbox(three_calls, written)
  let hub =
    hub(fn(call) {
      case field(call, "call_id") {
        "call" -> ready
        "call/1" -> done("{\"answer\":\"{\\\"name\\\":\\\"Ann\\\"}\"}")
        "call/2" ->
          Ok(#(200, "{\"state\":\"unknown\",\"content\":\"nobody knows\"}"))
        "call/3" -> done("not sent: the budget is used up")
        _ -> fake_hub.no_reply
      }
    })
  assert run(hub, fake) == turn.Answered
  let assert [asked] = sent(hub, "call_tools")
  assert field(asked, "arguments") == three_calls
  let calls = sent(hub, "call_tool")
  assert list.length(calls) == 3
  assert list.all(calls, fn(call) {
    string.contains(call.body, "\"whole\":true")
  })
  assert saved(written)
    == [
      "out.jsonl: {\"answer\":\"{\\\"name\\\":\\\"Ann\\\"}\"}\n"
      <> "{\"error\":\"nobody knows\"}\n"
      <> "{\"error\":\"not sent: the budget is used up\"}\n",
    ]
  assert string.contains(
    told(hub),
    "3 calls, 1 of them with an error, 1 with an unknown outcome",
  )
  assert string.contains(told(hub), "nobody knows")
}

pub fn nothing_is_called_while_the_person_is_asked_test() -> Nil {
  let written = process.new_subject()
  let fake = sandbox(three_calls, written)
  let hub =
    hub(fn(call) {
      case field(call, "call_id") {
        "call" -> waiting
        _ -> done("made")
      }
    })
  assert run(hub, fake) == turn.Waiting
  assert sent(hub, "call_tool") == []
  assert saved(written) == []
}

/// Its tool began to ask after the list was allowed. The turn waits, and what is
/// done already stays done.
pub fn a_call_that_needs_a_person_after_all_waits_test() -> Nil {
  let written = process.new_subject()
  let fake = sandbox(three_calls, written)
  let hub =
    hub(fn(call) {
      case field(call, "call_id") {
        "call" -> ready
        "call/3" -> waiting
        _ -> done("made")
      }
    })
  assert run(hub, fake) == turn.Waiting
  assert saved(written) == []
}

/// Otherwise the calls would be made and their answers lost.
pub fn nothing_is_called_without_a_place_for_the_answers_test() -> Nil {
  let seen = process.new_subject()
  let fake = {
    use _ <- fake_sandbox.start(in: launcher.Running, seen:)
    fake_sandbox.Now(
      Ok(agent_loop.sandbox_output(
        text: "",
        exit_code: 80,
        ending: agent_loop.exited,
        extent: agent_loop.whole,
      )),
    )
  }
  let hub = hub(fn(_) { ready })
  assert run(hub, fake) == turn.Answered
  assert sent(hub, "call_tools") == []
  assert string.contains(
    told(hub),
    "out.jsonl is missing or not a regular file",
  )
  // Nobody knows here whether the list had begun before.
  assert string.contains(told(hub), "some of its calls may have been made")
}

/// The sandbox may stop while the person decides, and forgets `/tmp`.
pub fn a_file_that_may_go_away_is_not_taken_test() -> Nil {
  let fake = sandbox(three_calls, process.new_subject())
  let hub = hub_that_asks("/tmp/in.jsonl", False, fn(_) { done("made") })
  assert run(hub, fake) == turn.Answered
  assert sent(hub, "call_tools") == []
  assert string.contains(told(hub), "Use another place")
}

pub fn a_refusal_of_the_list_calls_nothing_test() -> Nil {
  let written = process.new_subject()
  let fake = sandbox(three_calls, written)
  let hub = hub(fn(_) { done("not sent: the person denied this call") })
  assert run(hub, fake) == turn.Answered
  assert sent(hub, "call_tool") == []
  assert string.contains(told(hub), "the person denied")
}

/// No merge request for a commit that was not made.
pub fn nothing_follows_an_error_in_order_test() -> Nil {
  let written = process.new_subject()
  let fake = sandbox(three_calls, written)
  let hub =
    hub_that_asks("in.jsonl", True, fn(call) {
      case field(call, "call_id") {
        "call" -> ready
        "call/1" -> done("{\"answer\":\"made\"}")
        _ -> done("{\"error\":\"the tool failed: no\"}")
      }
    })
  assert run(hub, fake) == turn.Answered
  assert list.map(sent(hub, "call_tool"), field(_, "call_id"))
    == ["call/1", "call/2"]
  assert string.contains(told(hub), "3 calls, 2 of them with an error, 0 with")
}

/// The hub says that the calls depend on each other, whatever the model asked.
pub fn a_plan_is_made_in_order_test() -> Nil {
  let written = process.new_subject()
  let fake = sandbox(three_calls, written)
  let hub =
    hub(fn(call) {
      case field(call, "call_id") {
        "call" -> Ok(#(200, "{\"state\":\"ready\",\"content\":\"in_order\"}"))
        "call/1" -> done("{\"answer\":\"made\"}")
        _ -> done("{\"error\":\"the check of the plan failed\"}")
      }
    })
  assert run(hub, fake) == turn.Answered
  assert list.map(sent(hub, "call_tool"), field(_, "call_id"))
    == ["call/1", "call/2"]
}

pub fn a_long_list_is_made_in_its_order_test() -> Nil {
  let written = process.new_subject()
  let line = fn(number) {
    "{\"tool\":\"crm/find\",\"arguments\":{\"id\":"
    <> int.to_string(number)
    <> "}}"
  }
  let numbers = list.index_map(list.repeat(Nil, 20), fn(_, index) { index })
  let fake = sandbox(list.map(numbers, line) |> string.join("\n"), written)
  let hub =
    hub(fn(call) {
      case field(call, "call_id") {
        "call" -> ready
        _ ->
          json.object([#("answer", json.string(field(call, "arguments")))])
          |> json.to_string
          |> done
      }
    })
  assert run(hub, fake) == turn.Answered
  let assert [text] = saved(written)
  let answers =
    string.drop_start(text, string.length("out.jsonl: "))
    |> string.trim_end
    |> string.split("\n")
    |> list.map(json.parse(_, decode.at(["answer"], decode.string)))
  assert answers == list.map(numbers, fn(number) { Ok(line(number)) })
}

pub fn the_tool_is_there_only_when_the_claim_lists_it_test() -> Nil {
  let written = process.new_subject()
  let fake = sandbox(three_calls, written)
  let hub = hub(fn(_) { done("made") })
  let end = personal_script.run(hub.send, fake.launcher)
  assert end == turn.Answered
  assert sent(hub, "call_tools") == []
  assert string.contains(told(hub), "unknown tool")
}
