//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.): packages/agent/src/agent-loop.ts, commit 268d05b.
////
//// Behaviour of the process adapter: parallel calls, stop, crash.

import agent_loop/ports
import agent_loop/run_turn/processes
import agent_loop/run_turn_support as support
import agent_loop/tools
import gleam/erlang/process

pub fn calls_of_a_batch_run_at_the_same_time_test() -> Nil {
  let arrivals = process.new_subject()
  let meeting = process.new_name("batch-meeting")
  let ready = process.new_subject()
  process.spawn_unlinked(fn() {
    let registered = process.register(process.self(), meeting)
    process.send(ready, registered)
    let own = process.named_subject(meeting)
    case process.receive(own, 1000), process.receive(own, 1000) {
      Ok(first), Ok(second) -> {
        process.send(first, Nil)
        process.send(second, Nil)
      }
      _, _ -> process.send(arrivals, Nil)
    }
  })
  let assert Ok(Ok(Nil)) = process.receive(ready, 1000)
  let execute =
    processes.execute(
      fn(call: ports.ToolCall) {
        let go = process.new_subject()
        process.send(process.named_subject(meeting), go)
        case process.receive(go, 500) {
          Ok(Nil) -> tools.Returned(call.id, "met")
          Error(Nil) -> tools.Errored(call.id, "alone")
        }
      },
      fn() { False },
      10,
    )
  assert execute([support.read_call("a"), support.read_call("b")])
    == [tools.Returned("a", "met"), tools.Returned("b", "met")]
}

pub fn stop_kills_the_unfinished_call_before_its_effect_test() -> Nil {
  let effects = process.new_subject()
  let started = process.new_subject()
  let finished = support.cell(False)
  let execute =
    processes.execute(
      fn(call: ports.ToolCall) {
        case call.id {
          "fast" -> {
            process.send(started, Nil)
            tools.Returned(call.id, "kept")
          }
          _ -> {
            process.sleep(300)
            process.send(effects, Nil)
            finished.set(True)
            tools.Returned(call.id, "late")
          }
        }
      },
      fn() {
        case process.receive(started, 0) {
          Ok(Nil) -> {
            process.send(started, Nil)
            True
          }
          Error(Nil) -> False
        }
      },
      20,
    )
  assert execute([support.read_call("fast"), support.write_call("slow")])
    == [tools.Returned("fast", "kept"), tools.Aborted("slow")]
  assert process.receive(effects, 500) == Error(Nil)
  assert !finished.get()
}

pub fn crashed_call_is_an_error_and_leaves_no_message_test() -> Nil {
  let execute =
    processes.execute(
      fn(_) {
        process.kill(process.self())
        tools.Returned("a", "never")
      },
      fn() { False },
      10,
    )
  let outsider = process.spawn_unlinked(fn() { Nil })
  let monitor = process.monitor(outsider)
  process.sleep(20)
  let assert [tools.Errored("a", _)] = execute([support.read_call("a")])
  let selector =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
  let assert Ok(_) = process.selector_receive(selector, 100)
  assert process.selector_receive(process.new_selector(), 0) == Error(Nil)
}

pub fn death_of_the_caller_kills_the_call_before_its_effect_test() -> Nil {
  let started = process.new_subject()
  let effects = process.new_subject()
  let execute =
    processes.execute(
      fn(call: ports.ToolCall) {
        process.send(started, Nil)
        process.sleep(200)
        process.send(effects, Nil)
        tools.Returned(call.id, "late")
      },
      fn() { False },
      10,
    )
  let caller =
    process.spawn_unlinked(fn() { execute([support.write_call("w1")]) })
  let assert Ok(Nil) = process.receive(started, 1000)
  process.kill(caller)
  assert process.receive(effects, 500) == Error(Nil)
}

pub fn stop_before_launch_starts_no_call_test() -> Nil {
  let started = process.new_subject()
  let execute =
    processes.execute(
      fn(call: ports.ToolCall) {
        process.send(started, Nil)
        tools.Returned(call.id, "ran")
      },
      fn() { True },
      10,
    )
  assert execute([support.read_call("a"), support.read_call("b")])
    == [tools.Aborted("a"), tools.Aborted("b")]
  assert process.receive(started, 200) == Error(Nil)
}
