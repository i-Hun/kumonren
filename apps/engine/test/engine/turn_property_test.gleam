//// Keep the hub and sandbox across engines. A cut blocks the worker at a
//// particular request until its engine is killed, without a timing race.

import agent_loop
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client.{type Call, type Send}
import engine/journal
import engine/launcher
import engine/personal_script
import engine/renewal
import engine/turn
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/string
import qcheck

/// The first try of a model call and one each second of the model timeout.
const model_tries = 631

type Step {
  Work
  Fail
  Timeout
  DropReply
  DieMarked
  DieExecuted
}

type Last {
  Answer
  Disconnect
  Stop
  LoseClaim
  LoseAtModel
  Exhausted
}

pub fn a_replacement_engine_continues_the_same_turn_test() -> Nil {
  let config =
    qcheck.default_config()
    |> qcheck.with_seed(qcheck.seed(142))
    |> qcheck.with_test_count(48)
  let step =
    qcheck.map(qcheck.bounded_int(0, 5), fn(i) {
      case i {
        0 -> Work
        1 -> Fail
        2 -> Timeout
        3 -> DropReply
        4 -> DieMarked
        _ -> DieExecuted
      }
    })
  let last =
    qcheck.from_generators(qcheck.constant(Answer), [
      qcheck.constant(Disconnect),
      qcheck.constant(Stop),
      qcheck.constant(LoseClaim),
      qcheck.constant(LoseAtModel),
      qcheck.constant(Exhausted),
    ])
  let steps = qcheck.generic_list(step, qcheck.bounded_int(1, 5))
  qcheck.run(config, qcheck.tuple2(steps, last), check)
}

fn model(i: Int) -> String {
  "model-" <> int.to_string(i + 1)
}

// After the two opening messages each bash answer adds three entries:
// the reply, its dispatch marker and its result.
fn record(i: Int, offset: Int) -> String {
  "journal-" <> int.to_string(2 + i * 3 + offset)
}

fn check(scenario: #(List(Step), Last)) -> Nil {
  let #(steps, last) = scenario
  let seen = process.new_subject()
  let paid = process.new_subject()
  let n = list.length(steps)
  let commands =
    list.index_map(steps, fn(step, i) { #("run-" <> model(i), step) })
  let sandbox =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(command) {
      case list.key_find(commands, command) {
        Ok(Fail) ->
          fake_sandbox.Now(Error(agent_loop.sandbox_refused("failed")))
        Ok(Timeout) ->
          fake_sandbox.Now(
            Ok(agent_loop.sandbox_output(
              text: "",
              exit_code: 124,
              ending: agent_loop.timed_out,
              extent: agent_loop.whole,
            )),
          )
        Ok(Work)
        | Ok(DropReply)
        | Ok(DieMarked)
        | Ok(DieExecuted)
        | Error(Nil) -> fake_sandbox.printed("done")
      }
    })
  let hub =
    fake_hub.start(fn(action, call) {
      case action {
        "model-calls" -> {
          process.send(paid, call.key)
          case call.key == model(n) {
            False -> personal_script.bash("run-" <> call.key)
            True ->
              case last {
                LoseAtModel -> Ok(#(409, "{\"error\":\"claim_lost\"}"))
                Answer -> personal_script.says("done")
                Disconnect -> fake_hub.no_reply
                Exhausted ->
                  Ok(#(409, "{\"error\":\"turn_request_limit_reached\"}"))
                Stop | LoseClaim -> personal_script.bash("run-" <> call.key)
              }
          }
        }
        _ -> Ok(#(200, "{}"))
      }
    })
  // Observe attempts outside the fake's cache and before any refusal. The
  // launcher writes to this same trace, so dispatch order is observable too.
  let send = fn(call: Call) {
    case fake_hub.action(call) {
      "renew" -> personal_script.renewed
      action -> {
        let key = case action {
          "model-calls" | "events" -> call.key
          _ -> action
        }
        process.send(seen, key)
        let marker = record(n, 1)
        let result = record(n, 2)
        case last {
          Stop if key == marker -> personal_script.turn_stopped
          LoseClaim if key == result -> Ok(#(409, "{\"error\":\"claim_lost\"}"))
          Answer | Disconnect | Stop | LoseClaim | LoseAtModel | Exhausted ->
            hub.send(call)
        }
      }
    }
  }
  let cuts =
    list.index_map(steps, fn(step, i) {
      case step {
        DropReply -> Ok(After(model(i)))
        DieMarked -> Ok(After(record(i, 1)))
        DieExecuted -> Ok(Before(record(i, 2)))
        Work | Fail | Timeout -> Error(Nil)
      }
    })
    |> list.filter_map(fn(cut) { cut })
  let killed =
    list.map(cuts, fn(cut) { crash(send, sandbox.launcher, cut, seen) })
  let end = personal_script.run(send, sandbox.launcher)
  let calls = hub.calls()
  let journal = journal.read(hub.send, personal_script.claimed)
  renewal.stop(hub.pid)
  renewal.stop(sandbox.pid)

  assert killed == list.repeat(True, list.length(cuts))
  let asked =
    list.filter(calls, fn(call) { fake_hub.action(call) == "model-calls" })
  let keys = list.index_map(steps, fn(_, i) { model(i) })
  // A call without a reply goes again with the same key until the tries end.
  let tries = case last {
    Disconnect -> model_tries
    Answer | Stop | LoseClaim | LoseAtModel | Exhausted -> 1
  }
  assert personal_script.received(paid)
    == list.append(keys, list.repeat(model(n), tries))
  let assert Ok(entries) = journal
  let results = list.filter_map(entries, tool_result)
  assert list.length(results) == n
  let attempts = personal_script.received(seen)
  let assert ["history", "journal-0", ..attempts] = attempts
  let remaining =
    list.index_fold(steps, attempts, fn(rest, step, i) {
      let expected = work(step, i)
      let #(made, rest) = list.split(rest, list.length(expected))
      assert made == expected
      let assert [content, ..] = list.drop(results, i)
      case step {
        Fail -> {
          assert string.contains(content, "refused: failed")
        }
        Timeout -> {
          assert string.contains(content, "stopped after")
        }
        DieMarked | DieExecuted -> {
          assert agent_loop.sandbox_outcome_unknown(content)
        }
        Work | DropReply -> {
          assert string.contains(content, "[exit code 0]")
        }
      }
      case step {
        DropReply -> {
          let assert [first, replay] =
            list.filter(asked, fn(call) { call.key == model(i) })
          assert first.body == replay.body
        }
        Work | Fail | Timeout | DieMarked | DieExecuted -> Nil
      }
      rest
    })
  let assert ["steering", "context", key, ..tail] = remaining
  assert key == model(n)
  check_end(last, n, end, tail)
}

type Cut {
  Before(key: String)
  After(key: String)
}

fn crash(
  send: Send,
  launcher: launcher.Launcher,
  cut: Cut,
  seen: process.Subject(String),
) -> Bool {
  let reached = process.new_subject()
  let engine =
    process.spawn_unlinked(fn() {
      let intercept = fn(call: Call) {
        case call.key == cut.key {
          False -> send(call)
          True -> {
            // Lose the reply after the hub saved it, or die before the result
            // reaches the hub. The previous command has already returned.
            case cut {
              After(_) -> {
                let _ = send(call)
                Nil
              }
              Before(_) -> process.send(seen, call.key)
            }
            process.send(reached, True)
            process.sleep_forever()
            fake_hub.no_reply
          }
        }
      }
      let _ = personal_script.run(intercept, launcher)
      process.send(reached, False)
    })
  let result = process.receive(reached, within: 2000)
  renewal.stop(engine)
  result == Ok(True)
}

fn work(step: Step, i: Int) -> List(String) {
  let key = model(i)
  let ask = case step {
    DropReply -> [
      "steering",
      "context",
      key,
      "history",
      "steering",
      "context",
      key,
    ]
    Work | Fail | Timeout | DieMarked | DieExecuted -> [
      "steering",
      "context",
      key,
    ]
  }
  let command = "run-" <> key
  let dispatch = case step {
    DieMarked -> ["history"]
    DieExecuted -> [command, record(i, 2), "history"]
    Work | Fail | Timeout | DropReply -> [command]
  }
  list.flatten([
    ask,
    [record(i, 0), "steering", record(i, 1)],
    dispatch,
    [record(i, 2)],
  ])
}

fn check_end(last: Last, i: Int, end: turn.End, tail: List(String)) -> Nil {
  case last {
    Answer -> {
      assert end == turn.Answered
      assert tail == [record(i, 0), "steering", "finish"]
    }
    Disconnect -> {
      assert end == turn.Failed("model_unavailable")
      assert tail
        == list.append(list.repeat(model(i), model_tries - 1), ["fail"])
    }
    Exhausted -> {
      assert end == turn.Failed("turn_request_limit_reached")
      assert tail == ["fail"]
    }
    LoseAtModel -> {
      assert tail == []
      assert end == turn.ClaimLost
    }
    LoseClaim -> {
      assert end == turn.ClaimLost
      assert tail
        == [
          record(i, 0),
          "steering",
          record(i, 1),
          "run-" <> model(i),
          record(i, 2),
        ]
    }
    Stop -> {
      assert end == turn.Stopped
      // Only silencing a possibly open command and acknowledging the stop
      // are permitted after the refused marker.
      let before = [record(i, 0), "steering", record(i, 1)]
      let #(made, after) = list.split(tail, list.length(before))
      assert made == before
      assert after == ["stopped"]
        || after == ["stop", "state", "state", "stopped"]
    }
  }
}

/// The entry is not the result of a call.
type NoResult {
  NoResult
}

fn tool_result(entry: agent_loop.TurnEntry) -> Result(String, NoResult) {
  agent_loop.read_entry(
    entry,
    said: agent_loop.read_message(
      _,
      system: fn(_) { Error(NoResult) },
      user: fn(_) { Error(NoResult) },
      assistant: fn(_, _, _) { Error(NoResult) },
      tool_result: fn(_, content, _) { Ok(content) },
    ),
    dispatched: fn(_) { Error(NoResult) },
    held: fn(_) { Error(NoResult) },
  )
}
