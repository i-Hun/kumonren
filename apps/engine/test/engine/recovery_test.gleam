//// An engine that dies anywhere in a turn, and the next one that continues it
//// from the journal of the hub.

import engine/fake_hub.{type Hub}
import engine/hub_client.{type Call}
import engine/model_profile
import engine/personal_script
import engine/renewal
import engine/turn
import gleam/dynamic/decode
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
    claim_seconds: 900,
    question: "Compare",
    tools: [],
    sandbox: None,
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

fn output(content: String, calls: List(json.Json)) -> fake_hub.Reply {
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

/// The engine died before the turn ended.
type Died {
  Died
}

/// Runs the turn in an engine that dies at its request number `at`. Reads of
/// one batch run at once, so the number is taken from one place.
fn run_until(hub: Hub, at: Int, cut: Cut) -> Result(turn.End, Died) {
  let died = process.new_subject()
  let ended = process.new_subject()
  let counter = fake_hub.counter()
  let engine =
    process.spawn_unlinked(fn() {
      let send = fn(call) {
        let number = counter()
        case number >= at, cut {
          True, After if number == at -> {
            let _ = hub.send(call)
            process.send(died, Nil)
            process.sleep_forever()
            fake_hub.no_reply
          }
          True, Before | True, After -> {
            process.send(died, Nil)
            process.sleep_forever()
            fake_hub.no_reply
          }
          False, Before | False, After -> hub.send(call)
        }
      }
      process.send(ended, fake_hub.run(send, claimed))
    })
  let selector =
    process.new_selector()
    |> process.select_map(ended, Ok)
    |> process.select_map(died, fn(_) { Error(Died) })
  let assert Ok(outcome) = process.selector_receive(selector, within: 5000)
  // The other read of the batch may still run and finish, as in life.
  process.sleep(5)
  process.kill(engine)
  process.sleep(5)
  outcome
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

pub fn a_whole_turn_leaves_its_steps_in_the_journal_test() -> Nil {
  let hub = fake_hub.start(serve)
  assert fake_hub.run(hub.send, claimed) == turn.Answered
  assert list.map(of(hub.calls(), "events"), fn(call) { call.key })
    == [
      // The task; the reply; the marks; the results; the answer.
      "journal-0", "journal-2", "journal-3", "journal-5", "journal-7",
    ]
  assert !string.contains(journal(hub), unknown)
}

pub fn a_turn_continues_wherever_the_engine_died_test() -> Nil {
  let requests = {
    let hub = fake_hub.start(serve)
    assert fake_hub.run(hub.send, claimed) == turn.Answered
    list.length(hub.calls())
  }
  // The journal and opening, two model requests, two reads and a finish,
  // with a steering check before each model request, the reads and finish.
  assert requests == 17
  let points = list.repeat(Nil, requests) |> list.index_map(fn(_, i) { i + 1 })
  use at <- list.each(points)
  use cut <- list.each([Before, After])
  let hub = fake_hub.start(serve)
  assert run_until(hub, at, cut) == Error(Died)
  let before = hub.calls()
  assert fake_hub.run(hub.send, claimed) == turn.Answered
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
pub fn a_turn_survives_a_second_crash_test() -> Nil {
  let hub = fake_hub.start(serve)
  assert run_until(hub, 9, Before) == Error(Died)
  // Journal, unknown results, steering, context, model, reply, steering,
  // marks, read.
  assert run_until(hub, 9, Before) == Error(Died)
  assert fake_hub.run(hub.send, claimed) == turn.Answered
  assert times(journal(hub), unknown) == 4
}

pub fn a_lost_claim_ends_the_work_at_the_next_record_test() -> Nil {
  use lost <- list.each(["journal-0", "journal-2", "journal-3", "journal-5"])
  let hub = fake_hub.start(serve)
  let send = fn(call: Call) {
    case call.key == lost {
      True -> Ok(#(409, "{\"error\":\"claim_lost\"}"))
      False -> hub.send(call)
    }
  }
  assert fake_hub.run(send, claimed) == turn.ClaimLost
  let made = list.length(of(hub.calls(), "tool-calls"))
  // Without the marks no call runs.
  assert made
    == case lost {
      "journal-5" -> 2
      _ -> 0
    }
  assert of(hub.calls(), "fail") == []
}

const claim_lost = Ok(#(409, "{\"error\":\"claim_lost\"}"))

/// Record the full trace, including attempts to journal a refused tool call.
fn tool_turn(
  turn: hub_client.Turn,
  name: String,
  arguments: String,
  action: String,
  reply: fake_hub.Reply,
) -> #(turn.End, List(String)) {
  let tool =
    json.object([
      #("id", json.string("call")),
      #("name", json.string(name)),
      #("arguments", json.string(arguments)),
    ])
  let hub =
    fake_hub.start(fn(route, call) {
      case route, call.key {
        "model-calls", "model-1" -> output("", [tool])
        "model-calls", _ -> output("done", [])
        _, _ if route == action -> reply
        _, _ -> Ok(#(200, "{}"))
      }
    })
  let workers = process.new_subject()
  let send = fn(call) {
    case fake_hub.action(call) == action {
      True -> process.send(workers, process.self())
      False -> Nil
    }
    hub.send(call)
  }
  let end = fake_hub.run(send, turn)
  let calls = hub.calls()
  renewal.stop(hub.pid)
  // The loop's watcher also ends a worker blocked on the lost claim.
  let assert Ok(worker) = process.receive(workers, within: 0)
  let down =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(worker), fn(_) { Nil })
    |> process.selector_receive(within: 1000)
  assert down == Ok(Nil)
  let trace =
    list.map(calls, fn(call) {
      case fake_hub.action(call) {
        "events" | "model-calls" -> call.key
        route -> route
      }
    })
  #(end, trace)
}

const before_tool = [
  "history", "journal-0", "steering", "context", "model-1", "journal-2",
  "steering", "journal-3",
]

pub fn claim_loss_at_any_steering_read_ends_the_turn_immediately_test() -> Nil {
  // Refuse the poll after the opening, reply, tool results or final answer.
  use length <- list.each([2, 6, 11, 15])
  let hub = fake_hub.start(serve)
  let send = fn(call: Call) {
    case call.key == "steering" && list.length(hub.calls()) == length {
      True -> claim_lost
      False -> hub.send(call)
    }
  }
  assert fake_hub.run(send, claimed) == turn.ClaimLost
  let calls = hub.calls()
  renewal.stop(hub.pid)
  // No dispatch, model call, journal write or terminal report after loss.
  let trace = list.map(calls, fn(call) { call.key })
  let expected =
    list.append(before_tool, [
      "tool", "tool", "journal-5", "steering", "context", "model-2", "journal-7",
    ])
  assert trace == list.take(expected, length)
}

pub fn a_lost_claim_reading_a_report_ends_at_the_read_test() -> Nil {
  let #(end, trace) =
    tool_turn(
      claimed,
      "atlas.read",
      "{\"report\":\"a\"}",
      "tool-calls",
      claim_lost,
    )
  assert trace == list.append(before_tool, ["tool-calls"])
  assert end == turn.ClaimLost
}

pub fn a_lost_claim_on_a_result_tool_ends_both_kinds_of_turn_test() -> Nil {
  // The free profile has all result tools.
  let personal =
    hub_client.Turn(..personal_script.claimed, profile: model_profile.Free)
  use turn <- list.each([personal, claimed])
  use #(name, arguments, action) <- list.each([
    #("list_results", "{}", "list-results"),
    #("read_result", "{\"result\":1}", "read-result"),
    #("edit_result", "{\"result\":1,\"action\":\"remove\"}", "edit-result"),
  ])
  let #(end, trace) = tool_turn(turn, name, arguments, action, claim_lost)
  assert trace == list.append(before_tool, [action])
  assert end == turn.ClaimLost
}

pub fn other_tool_refusals_still_reach_the_model_test() -> Nil {
  use reply <- list.each([
    Ok(#(409, "{\"error\":\"unknown_result\"}")),
    Ok(#(404, "{\"error\":\"claim_lost\"}")),
  ])
  let personal =
    hub_client.Turn(..personal_script.claimed, profile: model_profile.Free)
  let #(end, trace) =
    tool_turn(personal, "list_results", "{}", "list-results", reply)
  assert trace
    == list.append(before_tool, [
      "list-results", "journal-4", "steering", "context", "model-2", "journal-5",
      "steering", "finish",
    ])
  assert end == turn.Answered
}

/// The reply was lost, so the steps may be stored: the turn is left to the next
/// engine, never failed.
pub fn a_silent_hub_leaves_the_turn_open_test() -> Nil {
  use silent <- list.each(["history", "journal-2", "steering", "context"])
  let hub = fake_hub.start(serve)
  let send = fn(call: Call) {
    case call.key == silent {
      True -> fake_hub.no_reply
      False -> hub.send(call)
    }
  }
  let claimed = hub_client.Turn(..claimed, claim_seconds: 3)
  assert fake_hub.run(send, claimed) == turn.Unconfirmed
  assert of(hub.calls(), "fail") == []
}

pub fn a_refused_record_fails_the_turn_test() -> Nil {
  let hub = fake_hub.start(serve)
  let send = fn(call: Call) {
    case call.key {
      "journal-2" -> Ok(#(422, "{\"error\":\"invalid_tool_call\"}"))
      _ -> hub.send(call)
    }
  }
  assert fake_hub.run(send, claimed) == turn.Failed("journal_refused")
}
