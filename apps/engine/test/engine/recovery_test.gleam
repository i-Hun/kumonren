//// An engine that dies anywhere in a turn, and the next one that continues it
//// from the journal of the hub.

import engine/fake_hub.{type Hub}
import engine/hub_client.{type Call}
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/string

const claimed =
  hub_client.Turn(
    id: "t1",
    token: "turn-token",
    model: "m",
    reports: ["a", "b"],
    claim_seconds: 900,
  )

const final =
  "{\"deltas\":[],\"aggregates\":[{\"name\":\"total_sessions_delta\",\"unit\":\"sessions\",\"value_a\":1,\"value_b\":1,\"value\":0,\"delta_pct\":0}],\"draft\":\"\"}"

const unknown = "исход неизвестен"

type Cut {
  /// The engine dies before its request reaches the hub, or after the hub
  /// served it and before the reply.
  Before
  After
}

fn output(content: String, calls: List(json.Json)) {
  let text =
    json.object([
      #("content", json.string(content)),
      #("tool_calls", json.preprocessed_array(calls)),
    ])
    |> json.to_string
  Ok(#(200, json.to_string(json.object([#("output", json.string(text))]))))
}

/// A model without a memory: it sees which reports are in its context and asks
/// for the missing ones, each time under a new id.
fn serve(action: String, call: Call) -> fake_hub.Reply {
  case action {
    "model-calls" -> {
      let read =
        list.filter(["a", "b"], fn(report) {
          !string.contains(call.body, "content of " <> report)
        })
        |> list.map(fn(report) {
          json.object([
            #("id", json.string(call.key <> "-" <> report)),
            #("name", json.string("atlas.read")),
            #("arguments", json.string("{\"report\":\"" <> report <> "\"}")),
          ])
        })
      case read {
        [] -> output(final, [])
        _ -> output("", read)
      }
    }
    "tool-calls" -> {
      let assert Ok(name) =
        json.parse(call.body, decode.at(["document"], decode.string))
      let content = "{\"rows\":\"content of " <> name <> "\"}"
      Ok(#(
        200,
        json.to_string(json.object([#("content", json.string(content))])),
      ))
    }
    _ -> Ok(#(200, "{\"state\":\"done\"}"))
  }
}

/// Runs the turn in an engine that dies at its request number `at`. Reads of
/// one batch run at once, so the number is taken from one place.
fn run_until(hub: Hub, at: Int, cut: Cut) -> Result(turn.End, Nil) {
  let died = process.new_subject()
  let ended = process.new_subject()
  let counter = counter()
  let engine =
    process.spawn_unlinked(fn() {
      let send = fn(call) {
        let number = counter()
        case number >= at, cut {
          True, After if number == at -> {
            let _ = hub.send(call)
            process.send(died, Nil)
            process.sleep_forever()
            Error(Nil)
          }
          True, _ -> {
            process.send(died, Nil)
            process.sleep_forever()
            Error(Nil)
          }
          False, _ -> hub.send(call)
        }
      }
      process.send(ended, turn.run(send, claimed, 0))
    })
  let selector =
    process.new_selector()
    |> process.select_map(ended, Ok)
    |> process.select_map(died, fn(_) { Error(Nil) })
  let assert Ok(outcome) = process.selector_receive(selector, within: 5000)
  // The other read of the batch may still run and finish, as in life.
  process.sleep(5)
  process.kill(engine)
  process.sleep(5)
  outcome
}

fn counter() -> fn() -> Int {
  let ready = process.new_subject()
  process.spawn_unlinked(fn() {
    let inbox = process.new_subject()
    process.send(ready, inbox)
    count(inbox, 1)
  })
  let assert Ok(inbox) = process.receive(ready, within: 1000)
  fn() { process.call(inbox, 1000, fn(reply) { reply }) }
}

fn count(inbox: process.Subject(process.Subject(Int)), number: Int) -> Nil {
  let reply = process.receive_forever(inbox)
  process.send(reply, number)
  count(inbox, number + 1)
}

fn of(calls: List(Call), action: String) -> List(Call) {
  list.filter(calls, fn(call) { fake_hub.action(call) == action })
}

fn journal(hub: Hub) -> String {
  let call =
    hub_client.Call("/internal/v1/turns/t1/history", "", "test", "{}", 1000)
  let assert Ok(#(200, body)) = hub.send(call)
  body
}

fn times(text: String, part: String) -> Int {
  list.length(string.split(text, part)) - 1
}

pub fn a_whole_turn_leaves_its_steps_in_the_journal_test() {
  let hub = fake_hub.start(serve)
  assert turn.run(hub.send, claimed, 0) == turn.Answered
  assert list.map(of(hub.calls(), "events"), fn(call) { call.key })
    == [
      // The task; the reply; the marks; the results; the answer.
      "journal-0", "journal-2", "journal-3", "journal-5", "journal-7",
    ]
  assert !string.contains(journal(hub), unknown)
}

pub fn a_turn_continues_wherever_the_engine_died_test() {
  let requests = {
    let hub = fake_hub.start(serve)
    assert turn.run(hub.send, claimed, 0) == turn.Answered
    list.length(hub.calls())
  }
  // journal, opening, context, model, reply, marks, two reads, results,
  // context, model, reply, finish.
  assert requests == 13
  let points = list.repeat(Nil, requests) |> list.index_map(fn(_, i) { i + 1 })
  use at <- list.each(points)
  use cut <- list.each([Before, After])
  let hub = fake_hub.start(serve)
  assert run_until(hub, at, cut) == Error(Nil)
  let before = hub.calls()
  assert turn.run(hub.send, claimed, 0) == turn.Answered
  let journal = journal(hub)

  // What has a result is not read again.
  let known =
    list.any(of(before, "events"), fn(call) { call.key == "journal-5" })
  let made = list.length(of(hub.calls(), "tool-calls"))
  case known {
    True -> {
      assert made == 2
    }
    False -> Nil
  }
  // A call that was marked and has no result is reported, not run again: only
  // a new call of the model reads the report.
  let marked =
    list.any(of(before, "events"), fn(call) { call.key == "journal-3" })
  assert times(journal, unknown)
    == case marked && !known {
      True -> 2
      False -> 0
    }
  list.each(["model-1-a", "model-1-b"], fn(id) {
    assert times(journal, "{\"kind\":\"started\",\"call_id\":\"" <> id) == 1
    assert times(journal, "{\"kind\":\"tool_result\",\"call_id\":\"" <> id) == 1
  })
  // A repeated model request is the same, so the hub answers it from its own
  // records and pays once.
  let asked = of(hub.calls(), "model-calls")
  list.each(asked, fn(call) {
    assert list.all(asked, fn(other) {
      other.key != call.key || other.body == call.body
    })
  })
}

/// Two crashes in one turn, each in the middle of its reads.
pub fn a_turn_survives_a_second_crash_test() {
  let hub = fake_hub.start(serve)
  assert run_until(hub, 7, Before) == Error(Nil)
  // journal, unknown results, context, model, reply, marks, read.
  assert run_until(hub, 7, Before) == Error(Nil)
  assert turn.run(hub.send, claimed, 0) == turn.Answered
  assert times(journal(hub), unknown) == 4
}

pub fn a_lost_claim_ends_the_work_at_the_next_record_test() {
  use lost <- list.each(["journal-0", "journal-2", "journal-3", "journal-5"])
  let hub = fake_hub.start(serve)
  let send = fn(call: Call) {
    case call.key == lost {
      True -> Ok(#(409, "{\"error\":\"claim_lost\"}"))
      False -> hub.send(call)
    }
  }
  assert turn.run(send, claimed, 0) == turn.ClaimLost
  let made = list.length(of(hub.calls(), "tool-calls"))
  // Without the marks no call runs.
  assert made
    == case lost {
      "journal-5" -> 2
      _ -> 0
    }
  assert of(hub.calls(), "fail") == []
}

/// The reply was lost, so the steps may be stored: the turn is left to the next
/// engine, never failed.
pub fn a_silent_hub_leaves_the_turn_open_test() {
  use silent <- list.each(["history", "journal-2", "context"])
  let hub = fake_hub.start(serve)
  let send = fn(call: Call) {
    case call.key == silent {
      True -> Error(Nil)
      False -> hub.send(call)
    }
  }
  assert turn.run(send, claimed, 0) == turn.Unconfirmed
  assert of(hub.calls(), "fail") == []
}

pub fn a_refused_record_fails_the_turn_test() {
  let hub = fake_hub.start(serve)
  let send = fn(call: Call) {
    case call.key {
      "journal-2" -> Ok(#(422, "{\"error\":\"invalid_tool_call\"}"))
      _ -> hub.send(call)
    }
  }
  assert turn.run(send, claimed, 0) == turn.Failed("journal_refused")
}
