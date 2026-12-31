//// A person stops the turn at any step of the loop: while the journal is
//// written, between steps, and while older steps are summarised. The hub then
//// refuses everything but the confirmation.

import engine/fake_hub.{type Hub}
import engine/hub_client.{type Call}
import engine/model_profile
import engine/turn
import gleam/bool
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string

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
    claim_seconds: 60,
    question: "Compare",
    tools: [],
    sandbox: None,
  )

/// Its renewals come every second.
const short = hub_client.Turn(..claimed, claim_seconds: 3)

const turn_stopped = Ok(#(409, "{\"error\":\"turn_stopped\"}"))

const final =
  "{\"deltas\":[],\"aggregates\":[{\"name\":\"total_sessions_delta\",\"unit\":\"sessions\",\"value_a\":1,\"value_b\":1,\"value\":0,\"delta_pct\":0}],\"draft\":\"\"}"

/// The steps of the whole turn, each with the key of its request. The two reads
/// run at once.
const steps = [
  "history", "journal-0", "steering", "context", "model-1", "journal-2",
  "steering", "journal-3", "tool", "tool", "journal-5", "steering", "context",
  "summary-3", "summary-3", "context", "model-2", "journal-7", "steering",
  "finish",
]

fn output(content: String, reports: List(String)) -> fake_hub.Reply {
  let calls =
    json.array(reports, fn(report) {
      json.object([
        #("id", json.string("read-" <> report)),
        #("name", json.string("atlas.read")),
        #("arguments", json.string("{\"report\":\"" <> report <> "\"}")),
      ])
    })
  let text =
    json.object([#("content", json.string(content)), #("tool_calls", calls)])
    |> json.to_string
  Ok(#(200, json.to_string(json.object([#("output", json.string(text))]))))
}

/// One reply with both reads, one summary, one answer.
fn start() -> Hub {
  let hub =
    fake_hub.start(fn(action, call) {
      case action, call.key {
        "model-calls", "model-1" -> output("", ["a", "b"])
        "model-calls", "model-2" -> output(final, [])
        "model-calls", _ -> output("the summary", [])
        "tool-calls", _ -> Ok(#(200, "{\"content\":\"{}\"}"))
        _, _ -> Ok(#(200, "{}"))
      }
    })
  let send = fn(call: Call) {
    let is_long = fn() {
      let journal = journal(hub)
      string.contains(journal, "tool_result")
      && !string.contains(journal, "the summary")
    }
    case fake_hub.action(call) {
      "context" -> {
        let long = is_long()
        // Also when the answer is another one: the fake reports the request.
        let ready = hub.send(call)
        use <- bool.guard(!long, ready)
        Ok(#(
          200,
          "{\"state\":\"summarize\",\"through\":3,\"source\":[],\"summary_tokens\":30,\"summary_bytes\":100}",
        ))
      }
      _ -> hub.send(call)
    }
  }
  fake_hub.Hub(..hub, send:)
}

fn journal(hub: Hub) -> String {
  let call =
    hub_client.Call("/internal/v1/turns/t1/history", "", "test", "{}", 1000)
  let assert Ok(#(200, body)) = hub.send(call)
  body
}

fn keys(calls: List(Call)) -> List(String) {
  list.map(calls, fn(call) { call.key })
  |> list.filter(fn(key) { key != "test" && key != "renew" })
}

/// Runs the turn. From request number `at` on, the hub knows of the stop. Gives
/// the keys that were served, and those that were refused.
fn run_stopped(hub: Hub, at: Int) -> #(turn.End, List(String), List(String)) {
  let refused = process.new_subject()
  let number = fake_hub.counter()
  let before = list.length(keys(hub.calls()))
  let send = fn(call: Call) {
    let is_stopped = number() >= at
    case fake_hub.action(call) {
      "stopped" -> hub.send(call)
      _ if is_stopped -> {
        process.send(refused, call.key)
        turn_stopped
      }
      _ -> hub.send(call)
    }
  }
  let end = fake_hub.run(send, claimed)
  #(end, list.drop(keys(hub.calls()), before), received(refused))
}

fn received(calls: process.Subject(a)) -> List(a) {
  case process.receive(calls, within: 0) {
    Ok(call) -> [call, ..received(calls)]
    Error(Nil) -> []
  }
}

pub fn a_stop_is_seen_at_every_step_test() -> Nil {
  let whole = start()
  assert fake_hub.run(whole.send, claimed) == turn.Answered
  assert keys(whole.calls()) == steps

  use index <- list.each(list.index_map(steps, fn(_, index) { index }))
  let #(end, served, refused) = run_stopped(start(), index + 1)
  assert end == turn.Stopped
  assert served == list.append(list.take(steps, index), ["stopped"])
  // The refused step is the last one: no failure is reported and nothing paid
  // is asked. Only the reads of a batch, and the record of what they gave,
  // may still be tried.
  let assert Ok(step) = list.drop(steps, index) |> list.first
  let tried = case step {
    "tool" ->
      list.drop(steps, index)
      |> list.take_while(fn(key) { key == "tool" })
      |> list.append(["journal-5"])
    _ -> [step]
  }
  assert refused == tried
}

/// The next engine continues the journal of a killed one, and then the person
/// stops the turn: before its first record, or in its model request.
pub fn a_reclaimed_turn_is_stopped_too_test() -> Nil {
  use hangs <- list.each([False, True])
  let hub = start()
  let reached = process.new_subject()
  let killed =
    process.spawn_unlinked(fn() {
      fake_hub.run(
        fn(call: Call) {
          case fake_hub.action(call) {
            "tool-calls" -> {
              process.send(reached, Nil)
              process.sleep_forever()
              fake_hub.no_reply
            }
            _ -> hub.send(call)
          }
        },
        claimed,
      )
    })
  let assert Ok(Nil) = process.receive(reached, within: 5000)
  process.kill(killed)

  let #(end, served) = case hangs {
    False -> {
      let #(end, served, refused) = run_stopped(hub, 2)
      assert refused == ["journal-5"]
      #(end, served)
    }
    True -> {
      let before = list.length(keys(hub.calls()))
      let end = fake_hub.run(hanging(hub, "model-2"), short)
      #(end, list.drop(keys(hub.calls()), before))
    }
  }
  assert end == turn.Stopped
  // The started reads are not run again.
  assert !list.contains(served, "tool")
  assert list.last(served) == Ok("stopped")
}

/// The request with this key never ends, and the next renewal tells of a stop.
fn hanging(hub: Hub, key: String) -> hub_client.Send {
  fn(call: Call) {
    case fake_hub.action(call), call.key {
      "renew", _ -> turn_stopped
      "model-calls", asked if asked == key -> {
        process.sleep_forever()
        fake_hub.no_reply
      }
      _, _ -> hub.send(call)
    }
  }
}

pub fn a_stop_interrupts_a_summary_request_test() -> Nil {
  let hub = start()
  let ends = process.new_subject()
  process.spawn(fn() {
    process.send(ends, fake_hub.run(hanging(hub, "summary-3"), short))
  })
  assert process.receive(ends, within: 5000) == Ok(turn.Stopped)
  // Neither the summary is stored nor the next request sent.
  let before = list.take_while(steps, fn(key) { key != "summary-3" })
  assert keys(hub.calls()) == list.append(before, ["stopped"])
  assert !string.contains(journal(hub), "the summary")
}

/// The record is stored but its reply is lost, and then comes the stop: the
/// repeat of the same record is refused, and the end is still `Stopped`.
pub fn a_stop_after_a_lost_reply_of_the_journal_test() -> Nil {
  use lost <- list.each(["journal-0", "journal-3", "journal-5"])
  let hub = start()
  let number = fake_hub.counter()
  let send = fn(call: Call) {
    case call.key == lost {
      True ->
        case number() {
          1 -> {
            let _ = hub.send(call)
            fake_hub.no_reply
          }
          _ -> turn_stopped
        }
      False -> hub.send(call)
    }
  }
  assert fake_hub.run(send, claimed) == turn.Stopped
  let made = keys(hub.calls())
  assert list.last(made) == Ok("stopped")
  assert !list.contains(made, "fail")
}
