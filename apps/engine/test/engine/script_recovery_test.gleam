//// Exercise the published sandbox mailbox through a real turn and Python.

import agent_loop
import engine/fake_hub
import engine/launcher
import engine/script_calls_fixture as fixture
import engine/turn
import gleam/erlang/process
import gleam/list
import gleam/string

pub type Slow {
  Timeout(seconds: Int, test_of: fn() -> Nil)
}

const program =
  "with open('prefix.log', 'a', encoding='utf-8') as marker:
    marker.write('ran\\n')
first = call_tool('catalog/read', {'id': 'first'})
print('result:', call_tool('catalog/read', {'id': first}))
"

pub fn a_new_claim_attaches_before_the_first_child_is_in_flight_test_() -> Slow {
  use <- Timeout(25)
  use fake, directory <- fixture.home_with_directory
  let hub =
    fixture.hub(program, fn(call) {
      fixture.answered(fixture.field(call, "call_id"))
    })
  let ready = process.new_subject()
  let port =
    launcher.Launcher(..fake.launcher, run: fn(command, seconds) {
      let outcome = fake.launcher.run(command, seconds)
      case outcome {
        Ok(output) if output.exit_code == 0 -> {
          case string.starts_with(output.text, "request\n") {
            True -> {
              // The worker has published, but the engine has not marked or sent
              // the request. If the test is interrupted, this port expires.
              process.send(ready, process.self())
              process.sleep(12_000)
              Error(agent_loop.sandbox_unavailable)
            }
            False -> outcome
          }
        }
        Ok(_) | Error(_) -> outcome
      }
    })
  let old = process.spawn_unlinked(fn() { fixture.run_with(hub.send, port) })
  let assert Ok(dispatch) = process.receive(ready, within: 8000)
  let down =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(dispatch), fn(_) { Nil })
  process.kill(old)
  let assert Ok(Nil) = process.selector_receive(down, within: 2000)
  assert fixture.sent(hub) == []

  assert fixture.run_claim(hub.send, fake.launcher, "recovered-claim")
    == turn.Answered
  let requests = fixture.sent(hub)
  assert list.map(requests, fn(request) { request.0 }) == ["call/1", "call/2"]
  let assert [_, #(_, second)] = requests
  assert string.contains(second, "call/1")
  assert string.contains(fixture.told(hub), "result: call/2")
  assert fixture.shell(directory, "cat prefix.log") == Ok("ran\n")
}

pub fn a_busy_hub_is_asked_again_for_the_same_call_test_() -> Slow {
  use <- Timeout(20)
  asks_again(Ok(#(503, "{\"error\":\"try_again\"}")))
}

pub fn a_lost_hub_reply_is_asked_again_for_the_same_call_test_() -> Slow {
  use <- Timeout(20)
  asks_again(fake_hub.no_reply)
}

/// The hub keeps a record for each call ID, so this never sends a call twice.
fn asks_again(reply: fake_hub.Reply) -> Nil {
  use fake <- fixture.home
  let calls = fake_hub.counter()
  let hub =
    fixture.hub(program, fn(call) {
      case calls() {
        1 -> reply
        _ -> fixture.answered(fixture.field(call, "call_id"))
      }
    })
  assert fixture.run(hub, fake) == turn.Answered
  assert list.map(fixture.sent(hub), fn(call) { call.0 })
    == ["call/1", "call/1", "call/2"]
  assert string.contains(fixture.told(hub), "result: call/2")
}

pub fn an_internal_error_of_the_hub_is_not_repeated_test() -> Nil {
  stops_on_unclear_reply(Ok(#(500, "{\"error\":\"internal\"}")))
}

pub fn a_program_lost_while_it_waited_says_what_it_had_done_test_() -> Slow {
  use <- Timeout(20)
  use fake, directory <- fixture.home_with_directory
  let calls = fake_hub.counter()
  let hub =
    fixture.hub(program, fn(_) {
      case calls() {
        1 -> fixture.answered("first")
        _ -> fixture.waiting
      }
    })
  assert fixture.run(hub, fake) == turn.Waiting
  // As after a stop of the sandbox: the files stay, the processes do not.
  let assert Ok(_) = fixture.cancel(directory)
  assert fixture.run_claim(hub.send, fake.launcher, "later-claim")
    == turn.Answered
  let told = fixture.told(hub)
  assert string.contains(told, "the program was lost")
  assert string.contains(told, "call 2 waited for a person and was not sent")
  assert string.contains(told, "[1 tool call]")
  assert !string.contains(told, "0 tool calls")
}

pub fn an_unrecognized_hub_state_is_not_a_tool_answer_test() -> Nil {
  stops_on_unclear_reply(
    Ok(#(
      200,
      "{\"state\":\"unexpected\",\"content\":\"{\\\"answer\\\":\\\"unexpected\\\"}\"}",
    )),
  )
}

pub fn a_malformed_hub_result_is_not_a_tool_answer_test() -> Nil {
  stops_on_unclear_reply(Ok(#(200, "{\"state\":\"done\",\"content\":17}")))
}

fn stops_on_unclear_reply(reply: fake_hub.Reply) -> Nil {
  use fake <- fixture.home
  let calls = fake_hub.counter()
  let hub =
    fixture.hub(program, fn(_) {
      case calls() {
        1 -> reply
        _ -> fixture.answered("must not be called")
      }
    })
  assert fixture.run(hub, fake) == turn.Answered
  assert list.map(fixture.sent(hub), fn(call) { call.0 }) == ["call/1"]
  assert string.contains(fixture.told(hub), "outcome is unknown")
}

pub fn recovery_refuses_a_symlink_at_the_kumonren_parent_test_() -> Slow {
  use <- Timeout(20)
  refuses_symlink(".kumonren", ".kumonren-real", "scripts")
}

pub fn recovery_refuses_a_symlink_at_the_scripts_parent_test_() -> Slow {
  use <- Timeout(20)
  refuses_symlink(".kumonren/scripts", ".kumonren/scripts-real", ".")
}

fn refuses_symlink(directory: String, moved: String, mailboxes: String) -> Nil {
  use fake, home <- fixture.home_with_directory
  let calls = fake_hub.counter()
  let hub =
    fixture.hub(program, fn(_) {
      case calls() {
        1 -> fixture.waiting
        _ -> fixture.answered("unexpected")
      }
    })
  assert fixture.run(hub, fake) == turn.Waiting
  let assert Ok(target) = string.split(moved, "/") |> list.last
  let assert Ok(_) =
    fixture.shell(
      home,
      "mv -- "
        <> directory
        <> " "
        <> moved
        <> " && ln -s -- "
        <> target
        <> " "
        <> directory,
    )
  let end = fixture.run_claim(hub.send, fake.launcher, "recovered-claim")
  let kept =
    fixture.shell(
      home,
      "set -- "
        <> moved
        <> "/"
        <> mailboxes
        <> "/*; test -f \"$1/live\" && test ! -e \"$1/cancel\"",
    )
  let assert Ok(_) =
    fixture.shell(
      home,
      "rm -- " <> directory <> " && mv -- " <> moved <> " " <> directory,
    )
  assert end == turn.Answered
  assert list.map(fixture.sent(hub), fn(call) { call.0 }) == ["call/1"]
  assert kept == Ok("")
}
