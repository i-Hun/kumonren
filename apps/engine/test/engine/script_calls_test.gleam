//// The tool `run_script` in a turn of the personal agent: a real Python program,
//// run here in place of the sandbox, calls tools of the hub.

import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call}
import engine/launcher
import engine/personal_script
import engine/script_calls_fixture as fixture
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/string

/// What EUnit reads from a `_test_` function: a test with its own time limit,
/// which gleeunit multiplies by ten.
pub type Slow {
  Timeout(seconds: Int, test_of: fn() -> Nil)
}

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
  case fixture.field(call, "call_id") {
    "call/1" ->
      fixture.answered(
        "[{\"id\":1,\"open\":true,\"note\":\"SECRET\"},{\"id\":2,\"open\":false},{\"id\":3,\"open\":true}]",
      )
    "call/2" -> fixture.answered("40")
    "call/3" -> fixture.answered("2")
    _ -> fake_hub.no_reply
  }
}

pub fn a_program_loops_over_calls_and_only_its_output_reaches_the_model_test() -> Nil {
  use fake <- fixture.home
  let hub = fixture.hub(sum, prices)
  assert fixture.run(hub, fake) == turn.Answered
  let ids = list.map(fixture.sent(hub), fn(call) { call.0 })
  assert ids == ["call/1", "call/2", "call/3"]
  assert string.contains(fixture.told(hub), "total 42")
  assert string.contains(fixture.told(hub), "3 tool calls")
  assert !string.contains(fixture.told(hub), "SECRET")
}

pub fn a_program_runs_its_prefix_once_across_successful_calls_test() -> Nil {
  let script =
    "with open('prefix.log', 'a', encoding='utf-8') as marker:
    marker.write('ran\\n')
first = call_tool('catalog/read', {'id': 'first'})
second = call_tool('catalog/read', {'id': first})
third = call_tool('catalog/read', {'id': second})
with open('prefix.log', encoding='utf-8') as marker:
    print('read chain:', third)
    print('prefix executions:', sum(1 for _ in marker))
"
  let hub =
    fixture.hub(script, fn(call) {
      let id = decode.at(["arguments", "id"], decode.string)
      case json.parse(fixture.field(call, "arguments"), id) {
        Ok("first") -> fixture.answered("second")
        Ok("second") -> fixture.answered("third")
        Ok("third") -> fixture.answered("done")
        _ -> fake_hub.no_reply
      }
    })
  fixture.home(fn(fake) {
    assert fixture.run(hub, fake) == turn.Answered
  })
  assert list.length(fixture.sent(hub)) == 3

  let content = decode.at(["content"], decode.string)
  let assert Ok(messages) =
    json.parse(fixture.told(hub), decode.at(["messages"], decode.list(content)))
  let assert Ok(output) = list.last(messages)
  let assert [completion, executions, ..] = string.split(output, "\n")
  assert completion == "read chain: done"
  assert executions == "prefix executions: 1"
}

pub fn approval_outlasts_the_claim_without_holding_a_foreground_command_test_() -> Slow {
  use <- Timeout(2)
  use fake <- fixture.home
  let script =
    "import time
with open('prefix.log', 'a', encoding='utf-8') as marker:
    marker.write('ran\\n')
time.sleep(2.6)
first = call_tool('catalog/read', {'id': 'one'})
second = call_tool('catalog/read', {'id': first})
third = call_tool('catalog/read', {'id': second})
with open('prefix.log', encoding='utf-8') as marker:
    print('prefix executions:', sum(1 for _ in marker))
print('finished:', third)
"
  let inquiries = fake_hub.counter()
  let executed = process.new_subject()
  let hub =
    fixture.hub(script, fn(call) {
      let id = fixture.field(call, "call_id")
      case id == "call/2" && inquiries() == 1 {
        True -> fixture.waiting
        False -> {
          process.send(executed, id)
          fixture.answered(id)
        }
      }
    })
  let activity = process.new_subject()
  let port =
    launcher.Launcher(..fake.launcher, run: fn(command, seconds) {
      process.send(activity, True)
      let outcome = fake.launcher.run(command, seconds)
      process.send(activity, False)
      outcome
    })

  assert fixture.run_with(hub.send, port) == turn.Waiting
  assert fake_sandbox.received(executed) == ["call/1"]
  // Every foreground command has returned before the approval wait begins.
  let commands = fake_sandbox.received(activity)
  assert commands != []
  assert list.fold(commands, 0, fn(open, started) {
      case started {
        True -> open + 1
        False -> open - 1
      }
    })
    == 0
  process.sleep(personal_script.claimed.claim_seconds * 1000 + 100)
  assert fake_sandbox.received(activity) == []
  assert fake_sandbox.received(executed) == []

  assert fixture.run_claim(hub.send, port, "renewed-claim") == turn.Answered
  let attempts = fixture.sent(hub)
  assert list.map(attempts, fn(call) { call.0 })
    == ["call/1", "call/2", "call/2", "call/3"]
  let assert [_, inquiry, approved, _] = attempts
  assert inquiry == approved
  assert fake_sandbox.received(executed) == ["call/2", "call/3"]
  assert list.count(hub.calls(), fn(call) { call.key == "model-1" }) == 1
  assert string.contains(fixture.told(hub), "prefix executions: 1")
  assert string.contains(fixture.told(hub), "finished: call/3")
}

const blocked_program =
  "with open('prefix.log', 'a', encoding='utf-8') as marker:
    marker.write('ran\\n')
call_tool('catalog/read', {'id': 'first'})
with open('after-first.log', 'w', encoding='utf-8') as marker:
    marker.write('advanced')
call_tool('catalog/read', {'id': 'second'})
"

pub fn a_new_worker_never_resends_a_call_with_no_published_reply_test_() -> Slow {
  use <- Timeout(20)
  use fake, directory <- fixture.home_with_directory
  let executed = process.new_subject()
  let hub =
    fixture.hub(blocked_program, fn(call) {
      process.send(executed, fixture.field(call, "call_id"))
      fixture.answered("accepted")
    })
  let in_flight = process.new_subject()
  let first =
    process.spawn_unlinked(fn() {
      fixture.run_with(
        fn(call: Call) {
          let answer = hub.send(call)
          case fake_hub.action(call) {
            "send" -> {
              // The fake hub performed the read, but the old dispatch will
              // never get the answer back to publish to the Python process.
              process.send(in_flight, process.self())
              process.sleep(10_000)
            }
            _ -> Nil
          }
          answer
        },
        fake.launcher,
      )
    })
  let assert Ok(dispatch) = process.receive(in_flight, within: 8000)
  let down =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(dispatch), fn(_) { Nil })
  process.kill(first)
  let assert Ok(Nil) = process.selector_receive(down, within: 1000)

  let end = fixture.run_claim(hub.send, fake.launcher, "recovered-claim")
  assert end == turn.Answered
  assert fake_sandbox.received(executed) == ["call/1"]
  assert list.map(fixture.sent(hub), fn(call) { call.0 }) == ["call/1"]
  assert list.count(hub.calls(), fn(call) { call.key == "model-1" }) == 1
  assert string.contains(fixture.told(hub), "outcome is unknown")
  assert fixture.shell(directory, "cat prefix.log; test ! -e after-first.log")
    == Ok("ran\n")
}

pub fn a_replaced_sandbox_does_not_restart_a_program_waiting_for_approval_test() -> Nil {
  use old, directory <- fixture.home_with_directory
  let inquiries = fake_hub.counter()
  let hub =
    fixture.hub(blocked_program, fn(_) {
      case inquiries() {
        1 -> fixture.waiting
        _ -> fixture.answered("approved")
      }
    })
  assert fixture.run(hub, old) == turn.Waiting
  let assert Ok(_) = fixture.cancel(directory)

  use replacement, empty_home <- fixture.home_with_directory
  assert fixture.run_claim(hub.send, replacement.launcher, "replacement-claim")
    == turn.Answered
  assert list.map(fixture.sent(hub), fn(call) { call.0 }) == ["call/1"]
  assert string.contains(fixture.told(hub), "the program was lost")
  assert string.contains(fixture.told(hub), "is not known")
  assert !string.contains(fixture.told(hub), "0 tool calls")
  assert fixture.shell(empty_home, "test ! -e prefix.log") == Ok("")
}

/// The hub would accept the first call on a second try. The program is not
/// asked again about it, so it takes the same way and sends nothing new.
pub fn a_refusal_is_not_asked_again_after_the_answer_of_a_person_test() -> Nil {
  use fake <- fixture.home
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
    fixture.hub(script, fn(call) {
      case fixture.field(call, "call_id") {
        "call/1" ->
          case first() {
            1 -> fixture.done("not sent: the server is not connected")
            _ -> fixture.answered("ok")
          }
        _ ->
          case second() {
            1 -> fixture.waiting
            _ -> fixture.answered("ok")
          }
      }
    })
  assert fixture.run(hub, fake) == turn.Waiting
  assert fixture.run(hub, fake) == turn.Answered
  let ids = list.map(fixture.sent(hub), fn(call) { call.0 })
  assert ids == ["call/1", "call/2", "call/2"]
  // The output of the program, as it stands in the request to the model.
  assert string.contains(fixture.told(hub), "refused\\n\\n[2 tool calls]")
}

pub fn an_oversized_request_never_reaches_the_hub_test() -> Nil {
  use fake <- fixture.home
  let hub =
    fixture.hub("call_tool('catalog/read', {'filter': 'x' * 1_000_001})", fn(_) {
      fixture.answered("unexpected")
    })
  assert fixture.run(hub, fake) == turn.Answered
  assert fixture.sent(hub) == []
  assert string.contains(fixture.told(hub), "more than 1000000 bytes")
}

pub fn a_sandbox_file_cannot_authorize_a_101st_call_test_() -> Slow {
  use <- Timeout(10)
  use fake <- fixture.home
  let script =
    "from pathlib import Path
import json, time
for number in range(1, 101):
    call_tool('catalog/read', {'id': number})
mailbox, = Path('.kumonren/scripts').iterdir()
temporary = mailbox / 'extra.tmp'
temporary.write_text(json.dumps({'tool': 'catalog/read', 'arguments': {'id': 101}}))
temporary.replace(mailbox / '101.request')
while not list(mailbox.glob('101.*.reply')):
    time.sleep(0.05)
print('continued after ' + 'call limit')
"
  let hub = fixture.hub(script, fn(_) { fixture.answered("ok") })
  assert fixture.run(hub, fake) == turn.Answered
  let expected =
    int.range(from: 100, to: 0, with: [], run: fn(ids, number) {
      ["call/" <> int.to_string(number), ..ids]
    })
  assert list.map(fixture.sent(hub), fn(call) { call.0 }) == expected
  assert string.contains(fixture.told(hub), "may make 100 calls")
  assert !string.contains(fixture.told(hub), "continued after call limit")
}

/// A refusal of the hub, such as a used up budget or a no of the person, is an
/// error the program can handle.
pub fn a_refused_call_raises_in_the_program_test() -> Nil {
  use fake <- fixture.home
  let script =
    "try:
    call_tool('crm/drop', {'id': 1})
except ToolError as error:
    print('refused:', error)
"
  let hub =
    fixture.hub(script, fn(_) {
      fixture.done("not sent: the budget is used up")
    })
  assert fixture.run(hub, fake) == turn.Answered
  assert string.contains(
    fixture.told(hub),
    "refused: not sent: the budget is used up",
  )
}

pub fn an_unknown_outcome_ends_the_program_test() -> Nil {
  use fake <- fixture.home
  let script =
    "for number in range(3):
    try:
        call_tool('crm/add', {'n': number})
    except Exception:
        pass
"
  let hub =
    fixture.hub(script, fn(_) {
      Ok(#(200, "{\"state\":\"unknown\",\"content\":\"nobody knows\"}"))
    })
  assert fixture.run(hub, fake) == turn.Answered
  assert list.length(fixture.sent(hub)) == 1
  assert string.contains(fixture.told(hub), "nobody knows")
}

pub fn a_program_that_fails_is_reported_with_what_it_printed_test() -> Nil {
  use fake <- fixture.home
  let hub =
    fixture.hub("print('begun')\nraise SystemExit(3)", fn(_) { fixture.waiting })
  assert fixture.run(hub, fake) == turn.Answered
  assert fixture.sent(hub) == []
  assert string.contains(fixture.told(hub), "begun")
  assert string.contains(fixture.told(hub), "exit code 3")
}
