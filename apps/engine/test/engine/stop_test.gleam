//// A person stops the turn while the engine works on it, against a scripted
//// hub. Three seconds of a claim give a renewal every second. What the journal
//// has to do with a stop is in `stop_steps_test`.

import engine/fake_hub
import engine/hub_client.{type Call}
import engine/model_profile
import engine/renewal
import engine/turn
import gleam/erlang/process.{type Pid, type Subject}
import gleam/list
import gleam/option.{None}

const claimed =
  hub_client.Turn(
    check: None,
    script: None,
    own_instructions: "",
    delegation: None,
    worktree: None,
    vision: hub_client.TextOnly,
    agent: None,
    profile: model_profile.Guided,
    id: "t1",
    token: "turn-token",
    model: "m",
    reports: ["a", "b"],
    claim_seconds: 3,
    question: "Compare",
    tools: [],
    sandbox: None,
  )

const turn_stopped = Ok(#(409, "{\"error\":\"turn_stopped\"}"))

const stored = Ok(#(200, "{}"))

/// Asks for both reports.
const reads =
  "{\"output\":\"{\\\"content\\\":\\\"\\\",\\\"tool_calls\\\":[{\\\"id\\\":\\\"1\\\",\\\"name\\\":\\\"atlas.read\\\",\\\"arguments\\\":\\\"{\\\\\\\"report\\\\\\\":\\\\\\\"a\\\\\\\"}\\\"},{\\\"id\\\":\\\"2\\\",\\\"name\\\":\\\"atlas.read\\\",\\\"arguments\\\":\\\"{\\\\\\\"report\\\\\\\":\\\\\\\"b\\\\\\\"}\\\"}]}\"}"

type Seen {
  Seen(action: String, call: Call, by: Pid)
}

/// Keeps the journal, and replies to every other route and reports it.
fn hub(
  calls: Subject(Seen),
  reply: fn(String) -> fake_hub.Reply,
) -> hub_client.Send {
  let kept = fake_hub.start(fn(_, _) { fake_hub.no_reply })
  fn(call: Call) {
    case fake_hub.action(call) {
      "events" | "history" | "context" | "steering" -> kept.send(call)
      action -> {
        process.send(calls, Seen(action, call, process.self()))
        reply(action)
      }
    }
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

fn for_a_minute() -> fake_hub.Reply {
  process.sleep(60_000)
  fake_hub.no_reply
}

/// Only an interrupted turn ends before the test gives up after five seconds.
fn ends_as(send: hub_client.Send, end: turn.End) -> Bool {
  let ends = process.new_subject()
  process.spawn(fn() { process.send(ends, fake_hub.run(send, claimed)) })
  process.receive(ends, within: 5000) == Ok(end)
}

pub fn stop_interrupts_a_model_call_test() -> Nil {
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

pub fn stop_interrupts_a_tool_call_test() -> Nil {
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
  assert actions(made)
    == ["model-calls", "tool-calls", "tool-calls", "renew", "stopped"]
  let assert [_, first, second, ..] = made
  // Each call has a process of its own, which dies right after the loop.
  process.sleep(100)
  assert !process.is_alive(first.by)
  assert !process.is_alive(second.by)
}

pub fn a_turn_without_reports_may_be_stopped_too_test() -> Nil {
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action) {
      case action {
        "stopped" -> stored
        _ -> turn_stopped
      }
    })
  assert fake_hub.run(send, hub_client.Turn(..claimed, reports: []))
    == turn.Stopped
  assert actions(received(calls)) == ["model-calls", "stopped"]
}

/// The hub closes such a turn when the lease ends. Until then the engine tells
/// it again, unless the answer was clear.
pub fn a_stop_that_the_hub_does_not_confirm_test() -> Nil {
  use #(reply, end, repeated) <- list.each([
    #(fake_hub.no_reply, turn.Unconfirmed, True),
    #(Ok(#(503, "{\"error\":\"try_again\"}")), turn.Unconfirmed, True),
    #(Ok(#(500, "{\"error\":\"internal\"}")), turn.Unconfirmed, False),
    #(Ok(#(409, "{\"error\":\"claim_lost\"}")), turn.ClaimLost, False),
  ])
  let calls = process.new_subject()
  let send =
    hub(calls, fn(action) {
      case action {
        "stopped" -> reply
        _ -> turn_stopped
      }
    })
  assert fake_hub.run(send, claimed) == end
  let assert ["model-calls", ..stops] = actions(received(calls))
  assert list.unique(stops) == ["stopped"]
  assert { list.length(stops) > 3 } == repeated
  assert repeated || stops == ["stopped"]
}

pub fn work_that_ends_leaves_no_process_test() -> Nil {
  let calls = process.new_subject()
  let send = hub(calls, fn(_) { for_a_minute() })
  let workers = process.new_subject()
  assert renewal.during(
      send,
      claimed,
      fn(_) {
        process.send(workers, process.self())
        process.sleep(2500)
        "done"
      },
      fn(_) { False },
      None,
    )
    == renewal.Finished("done")
  let assert Ok(worker) = process.receive(workers, within: 0)
  let assert [renewing] = received(calls)
  assert !process.is_alive(worker)
  assert !process.is_alive(renewing.by)
}

/// The engine keeps nothing, so a defect ends it and a new one starts clean.
pub fn a_crash_of_the_work_ends_the_engine_test() -> Nil {
  let calls = process.new_subject()
  let send = hub(calls, fn(_) { stored })
  let engine =
    process.spawn_unlinked(fn() {
      renewal.during(
        send,
        claimed,
        fn(_) {
          process.sleep(2500)
          panic as "a defect"
        },
        fn(_) { False },
        None,
      )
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
