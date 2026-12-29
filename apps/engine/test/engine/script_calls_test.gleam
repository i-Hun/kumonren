//// The tool `run_script` in a turn of the personal agent: a real Python program,
//// run here in place of the sandbox, calls tools of the hub.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call, Turn}
import engine/launcher
import engine/personal_script
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/string
import shellout

/// What EUnit reads from a `_test_` function: a test with its own time limit,
/// which gleeunit multiplies by ten.
pub type Slow {
  Timeout(seconds: Int, test_of: fn() -> Nil)
}

/// The commands run in an empty home directory of this test.
fn home(check: fn(fake_sandbox.Fake) -> Nil) -> Nil {
  use fake, _, _ <- home_with_output
  check(fake)
}

/// Gives also the directory and the sizes of what the commands printed.
fn home_with_output(
  check: fn(fake_sandbox.Fake, String, process.Subject(Int)) -> Nil,
) -> Nil {
  let sizes = process.new_subject()
  let assert Ok(made) =
    shellout.command(
      run: "mktemp",
      with: ["-d", "-p", "build", "script.XXXXXXXX"],
      in: ".",
      opt: [],
    )
  let directory = string.trim(made)
  let seen = process.new_subject()
  let fake = {
    use command <- fake_sandbox.start(in: launcher.Running, seen:)
    case
      shellout.command(run: "sh", with: ["-c", command], in: directory, opt: [])
    {
      Ok(output) -> {
        process.send(sizes, string.code_unit_size(output))
        fake_sandbox.printed(output)
      }
      Error(#(exit_code, text)) ->
        fake_sandbox.Now(
          Ok(agent_loop.sandbox_output(
            text:,
            exit_code:,
            ending: agent_loop.exited,
            extent: agent_loop.whole,
          )),
        )
    }
  }
  check(fake, directory, sizes)
  let assert Ok(_) =
    shellout.command(run: "rm", with: ["-rf", directory], in: ".", opt: [])
  Nil
}

/// The model runs the program once and ends the turn.
fn hub(script: String, answer: fn(Call) -> fake_hub.Reply) -> fake_hub.Hub {
  use action, call <- fake_hub.start
  case action, call.key {
    "model-calls", "model-1" ->
      personal_script.asks_with("run_script", [
        #("script", json.string(script)),
      ])
    "model-calls", _ -> personal_script.says("finished")
    "send", _ -> answer(call)
    "renew", _ -> personal_script.renewed
    _, _ -> Ok(#(200, "{\"state\":\"done\"}"))
  }
}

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

fn field(call: Call, name: String) -> String {
  let assert Ok(value) = json.parse(call.body, decode.at([name], decode.string))
  value
}

fn sent(hub: fake_hub.Hub) -> List(#(String, String)) {
  hub.calls()
  |> list.filter(fn(call) { fake_hub.action(call) == "send" })
  |> list.map(fn(call) { #(field(call, "call_id"), field(call, "arguments")) })
}

/// What the model hears after the call.
fn told(hub: fake_hub.Hub) -> String {
  let assert Ok(call) =
    hub.calls()
    |> list.filter(fn(call) { fake_hub.action(call) == "model-calls" })
    |> list.last
  field(call, "input")
}

fn done(content: String) -> fake_hub.Reply {
  let body =
    json.object([
      #("state", json.string("done")),
      #("content", json.string(content)),
    ])
  Ok(#(200, json.to_string(body)))
}

fn answered(text: String) -> fake_hub.Reply {
  done(json.to_string(json.object([#("answer", json.string(text))])))
}

const waiting = Ok(#(200, "{\"state\":\"waiting\"}"))

/// Lists the items, reads each open one and prints a sum.
const sum =
  "import json
total = 0
for item in json.loads(call_tool('crm/list', {})):
    if item['open']:
        total += int(call_tool('crm/price', {'id': item['id']}))
print('total', total)
"

fn prices(call: Call) -> fake_hub.Reply {
  case field(call, "call_id") {
    "call/1" ->
      answered(
        "[{\"id\":1,\"open\":true,\"note\":\"SECRET\"},{\"id\":2,\"open\":false},{\"id\":3,\"open\":true}]",
      )
    "call/2" -> answered("40")
    "call/3" -> answered("2")
    _ -> fake_hub.no_reply
  }
}

pub fn a_program_loops_over_calls_and_only_its_output_reaches_the_model_test() -> Nil {
  use fake <- home
  let hub = hub(sum, prices)
  assert run(hub, fake) == turn.Answered
  let ids = list.map(sent(hub), fn(call) { call.0 })
  assert ids == ["call/1", "call/2", "call/3"]
  assert string.contains(told(hub), "total 42")
  assert string.contains(told(hub), "3 tool calls")
  assert !string.contains(told(hub), "SECRET")
}

/// The hub asks a person about the second call. The turn that goes on from the
/// journal runs the same program without asking the model again.
pub fn a_call_that_needs_a_person_stops_the_program_until_the_answer_test() -> Nil {
  use fake <- home
  let held = fake_hub.counter()
  let hub =
    hub(sum, fn(call) {
      case field(call, "call_id") {
        "call/2" ->
          case held() {
            1 -> waiting
            _ -> prices(call)
          }
        _ -> prices(call)
      }
    })
  assert run(hub, fake) == turn.Waiting
  assert run(hub, fake) == turn.Answered
  let ids = list.map(sent(hub), fn(call) { call.0 })
  assert ids == ["call/1", "call/2", "call/2", "call/3"]
  assert list.count(hub.calls(), fn(call) { call.key == "model-1" }) == 1
  assert string.contains(told(hub), "total 42")
}

/// Two answers, the first one large; the hub asks a person about the third call.
fn large_answers() -> fake_hub.Hub {
  let script =
    "for number in range(3):
    size = len(call_tool('crm/read', {'n': number}))
print('done')
"
  let held = fake_hub.counter()
  use call <- hub(script)
  case field(call, "call_id") {
    "call/1" -> answered(string.repeat("ab'\n", 100_000))
    "call/3" ->
      case held() {
        1 -> waiting
        _ -> answered("ok")
      }
    _ -> answered("ok")
  }
}

/// The answers stay in the sandbox when the program goes on.
pub fn earlier_answers_are_not_downloaded_again_test() -> Nil {
  use fake, _, sizes <- home_with_output
  let hub = large_answers()
  assert run(hub, fake) == turn.Waiting
  let _ = fake_sandbox.received(sizes)
  assert run(hub, fake) == turn.Answered
  let ids = list.map(sent(hub), fn(call) { call.0 })
  assert ids == ["call/1", "call/2", "call/3", "call/3"]
  assert int.sum(fake_sandbox.received(sizes)) < 5000
}

/// The file of a call must hold the same request to count as its answer.
pub fn a_file_of_another_request_is_no_answer_test() -> Nil {
  use fake, directory, _ <- home_with_output
  let hub = large_answers()
  assert run(hub, fake) == turn.Waiting
  let assert Ok(_) =
    shellout.command(
      run: "sh",
      with: ["-c", "sed -i 's/crm.read/crm.reed/' .kumonren/scripts/*/2.json"],
      in: directory,
      opt: [],
    )
  assert run(hub, fake) == turn.Answered
  let ids = list.map(sent(hub), fn(call) { call.0 })
  assert ids == ["call/1", "call/2", "call/3", "call/2", "call/3"]
}

/// The hub would accept the first call on a second try. The program is not
/// asked again about it, so it takes the same way and sends nothing new.
pub fn a_refusal_is_not_asked_again_after_the_answer_of_a_person_test() -> Nil {
  use fake <- home
  let script =
    "try:
    call_tool('crm/add', {'n': 1})
    print('added')
except ToolError:
    print('refused')
    call_tool('crm/add', {'n': 2})
"
  let first = fake_hub.counter()
  let second = fake_hub.counter()
  let hub =
    hub(script, fn(call) {
      case field(call, "call_id") {
        "call/1" ->
          case first() {
            1 -> done("not sent: the server is not connected")
            _ -> answered("ok")
          }
        _ ->
          case second() {
            1 -> waiting
            _ -> answered("ok")
          }
      }
    })
  assert run(hub, fake) == turn.Waiting
  assert run(hub, fake) == turn.Answered
  let ids = list.map(sent(hub), fn(call) { call.0 })
  assert ids == ["call/1", "call/2", "call/2"]
  // The output of the program, as it stands in the request to the model.
  assert string.contains(told(hub), "refused\\n\\n[2 tool calls]")
}

/// The files are in the sandbox, where the model can write them.
pub fn files_written_by_the_program_do_not_lift_the_limit_of_calls_test_() -> Slow {
  // A hundred runs of the program take minutes on a busy host.
  use <- Timeout(60)
  use fake <- home
  let script =
    "import json, sys
directory = sys.argv[1]
for n in range(1, 151):
    request = json.dumps({'tool': 'crm/x', 'arguments': {}})
    with open('%s/%d.json' % (directory, n), 'w') as file:
        file.write('{\\\"request\\\":%s,\\\"reply\\\":{\\\"answer\\\":\\\"\\\"}}' % json.dumps(request))
for n in range(150):
    call_tool('crm/x', {})
"
  let hub = hub(script, fn(_) { waiting })
  assert run(hub, fake) == turn.Answered
  assert sent(hub) == []
  assert string.contains(told(hub), "may make 100 calls")
}

/// A refusal of the hub, such as a used up budget or a no of the person, is an
/// error the program can handle.
pub fn a_refused_call_raises_in_the_program_test() -> Nil {
  use fake <- home
  let script =
    "try:
    call_tool('crm/drop', {'id': 1})
except ToolError as error:
    print('refused:', error)
"
  let hub = hub(script, fn(_) { done("not sent: the budget is used up") })
  assert run(hub, fake) == turn.Answered
  assert string.contains(told(hub), "refused: not sent: the budget is used up")
}

pub fn an_unknown_outcome_ends_the_program_test() -> Nil {
  use fake <- home
  let script =
    "for number in range(3):
    try:
        call_tool('crm/add', {'n': number})
    except Exception:
        pass
"
  let hub =
    hub(script, fn(_) {
      Ok(#(200, "{\"state\":\"unknown\",\"content\":\"nobody knows\"}"))
    })
  assert run(hub, fake) == turn.Answered
  assert list.length(sent(hub)) == 1
  assert string.contains(told(hub), "nobody knows")
}

pub fn a_program_that_fails_is_reported_with_what_it_printed_test() -> Nil {
  use fake <- home
  let hub = hub("print('begun')\nraise SystemExit(3)", fn(_) { waiting })
  assert run(hub, fake) == turn.Answered
  assert sent(hub) == []
  assert string.contains(told(hub), "begun")
  assert string.contains(told(hub), "exit code 3")
}
