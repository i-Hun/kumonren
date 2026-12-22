//// A person stops the turn while the engine works on it, against a scripted
//// hub. Three seconds of a claim give a renewal every second.

import engine/hub_client.{type Call}
import engine/renewal
import engine/turn
import gleam/erlang/process.{type Pid, type Subject}
import gleam/list
import gleam/string

const claimed =
  hub_client.Turn(
    id: "t1",
    token: "turn-token",
    model: "m",
    reports: ["a", "b"],
    claim_seconds: 3,
  )

const turn_stopped = Ok(#(409, "{\"error\":\"turn_stopped\"}"))

const stored = Ok(#(200, "{}"))

/// Asks for both reports.
const reads =
  "{\"output\":\"{\\\"content\\\":\\\"\\\",\\\"tool_calls\\\":[{\\\"id\\\":\\\"1\\\",\\\"name\\\":\\\"atlas.read\\\",\\\"arguments\\\":\\\"{\\\\\\\"report\\\\\\\":\\\\\\\"a\\\\\\\"}\\\"},{\\\"id\\\":\\\"2\\\",\\\"name\\\":\\\"atlas.read\\\",\\\"arguments\\\":\\\"{\\\\\\\"report\\\\\\\":\\\\\\\"b\\\\\\\"}\\\"}]}\"}"

type Seen {
  Seen(action: String, call: Call, by: Pid)
}

type Reply =
  Result(#(Int, String), Nil)

fn hub(calls: Subject(Seen), reply: fn(String) -> Reply) -> hub_client.Send {
  fn(call: Call) {
    let assert Ok(action) = string.split(call.path, "/") |> list.last
    process.send(calls, Seen(action, call, process.self()))
    reply(action)
  }
}

fn received(calls: Subject(Seen)) -> List(Seen) {
  case process.receive(calls, within: 0) {
    Ok(call) -> [call, ..received(calls)]
    Error(Nil) -> []
  }
}

fn actions(calls: List(Seen)) -> List(String) {
  list.map(calls, fn(seen) { seen.action })
}

fn for_a_minute() -> Reply {
  process.sleep(60_000)
  Error(Nil)
}

/// Only an interrupted turn ends before the test gives up after five seconds.
fn ends_as(send: hub_client.Send, end: turn.End) -> Bool {
  let ends = process.new_subject()
  process.spawn(fn() { process.send(ends, turn.run(send, claimed, 0)) })
  process.receive(ends, within: 5000) == Ok(end)
}

pub fn stop_interrupts_a_model_call_test() {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action) {
      case action {
        "model-calls" -> for_a_minute()
        "renew" -> turn_stopped
        _ -> stored
      }
    })
  assert ends_as(send, turn.Stopped)
  let made = received(calls)
  assert actions(made) == ["model-calls", "renew", "stopped"]
  let assert [working, renewing, confirmed] = made
  assert !process.is_alive(working.by)
  assert !process.is_alive(renewing.by)
  assert confirmed.call.token == "turn-token"
  assert confirmed.call.key == "stopped"
}

pub fn stop_interrupts_a_tool_call_test() {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action) {
      case action {
        "model-calls" -> Ok(#(200, reads))
        "tool-calls" -> for_a_minute()
        "renew" -> turn_stopped
        _ -> stored
      }
    })
  assert ends_as(send, turn.Stopped)
  let made = received(calls)
  assert actions(made) == ["model-calls", "tool-calls", "renew", "stopped"]
  let assert [_, working, ..] = made
  assert !process.is_alive(working.by)
}

/// The agent loop reports its end once, and the refusal of that is no failure.
pub fn a_step_refused_after_stop_ends_the_turn_as_stopped_test() {
  use refused <- list.each(["model-calls", "tool-calls"])
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action) {
      case action {
        "stopped" -> stored
        "model-calls" if refused != "model-calls" -> Ok(#(200, reads))
        _ -> turn_stopped
      }
    })
  assert turn.run(send, claimed, 0) == turn.Stopped
  let made = actions(received(calls))
  assert list.drop(made, list.length(made) - 3) == [refused, "fail", "stopped"]
}

pub fn a_turn_without_reports_may_be_stopped_too_test() {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action) {
      case action {
        "stopped" -> stored
        _ -> turn_stopped
      }
    })
  assert turn.run(send, hub_client.Turn(..claimed, reports: []), 0)
    == turn.Stopped
  assert actions(received(calls)) == ["fail", "stopped"]
}

/// The hub closes such a turn when the lease ends.
pub fn a_stop_that_the_hub_does_not_confirm_test() {
  use #(reply, end, times) <- list.each([
    #(Error(Nil), turn.Unconfirmed, 3),
    #(Ok(#(503, "{\"error\":\"try_again\"}")), turn.Unconfirmed, 3),
    #(Ok(#(500, "{\"error\":\"internal\"}")), turn.Unconfirmed, 1),
    #(Ok(#(409, "{\"error\":\"claim_lost\"}")), turn.ClaimLost, 1),
  ])
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action) {
      case action {
        "stopped" -> reply
        _ -> turn_stopped
      }
    })
  assert turn.run(send, claimed, 0) == end
  let made = received(calls)
  assert actions(made)
    == list.append(["model-calls", "fail"], list.repeat("stopped", times))
}

pub fn work_that_ends_leaves_no_process_test() {
  let calls = process.new_subject()
  let send = hub(calls, fn(_) { for_a_minute() })
  let workers = process.new_subject()
  assert renewal.during(send, claimed, fn() {
      process.send(workers, process.self())
      process.sleep(2500)
      "done"
    })
    == renewal.Finished("done")
  let assert Ok(worker) = process.receive(workers, within: 0)
  let assert [renewing] = received(calls)
  assert !process.is_alive(worker)
  assert !process.is_alive(renewing.by)
}

/// The engine keeps nothing, so a defect ends it and a new one starts clean.
pub fn a_crash_of_the_work_ends_the_engine_test() {
  let calls = process.new_subject()
  let send = hub(calls, fn(_) { stored })
  let engine =
    process.spawn_unlinked(fn() {
      renewal.during(send, claimed, fn() {
        process.sleep(2500)
        panic as "a defect"
      })
    })
  let monitor = process.monitor(engine)
  let down =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive(within: 6000)
  let assert Ok(process.ProcessDown(reason: process.Abnormal(_), ..)) = down
  let assert [renewing, ..] = received(calls)
  process.sleep(100)
  assert !process.is_alive(renewing.by)
}
