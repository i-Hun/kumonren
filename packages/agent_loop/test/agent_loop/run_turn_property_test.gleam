//// One generated list is one turn, including all its restarts. Only writes
//// acknowledged by the recording port survive a lost journal connection.

import agent_loop as loop
import agent_loop/run_turn/domain.{type Entry, Dispatched}
import agent_loop/run_turn_support as support
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import qcheck

type Step {
  Read
  Write
  Fail
  Timeout
  DropAnswer
  CrashRead
  CrashWrite
}

type Last {
  Finish
  Disconnect
  Stop
  LoseClaim
  KeepCalling
}

type Event {
  Ask(Int)
  Save(Entry)
  Reject(Entry)
  Run(String)
  End(loop.TurnEnd)
}

pub fn the_journal_bounds_work_across_restarts_test() -> Nil {
  let config =
    qcheck.default_config()
    |> qcheck.with_seed(qcheck.seed(141))
    |> qcheck.with_test_count(100)
  let step =
    qcheck.map(qcheck.bounded_int(0, 6), fn(i) {
      case i {
        0 -> Read
        1 -> Write
        2 -> Fail
        3 -> Timeout
        4 -> DropAnswer
        5 -> CrashRead
        _ -> CrashWrite
      }
    })
  let steps = qcheck.generic_list(step, qcheck.bounded_int(0, 7))
  let last =
    qcheck.from_generators(qcheck.constant(KeepCalling), [
      qcheck.constant(Finish),
      qcheck.constant(Disconnect),
      qcheck.constant(Stop),
      qcheck.constant(LoseClaim),
    ])
  qcheck.run(config, qcheck.tuple2(steps, last), check)
}

fn call(step: Step, number: Int) -> loop.ToolCall {
  let id = int.to_string(number)
  case step {
    Write | CrashWrite -> support.write_call(id)
    Read | Fail | Timeout | DropAnswer | CrashRead -> support.read_call(id)
  }
}

fn check(scenario: #(List(Step), Last)) -> Nil {
  let #(steps, last) = scenario
  let next = list.length(steps) + 1
  let limit = case last {
    KeepCalling -> next - 1
    Finish | Disconnect | Stop | LoseClaim -> next + 2
  }
  // Each round has two polls bracketed by controls, one request, three
  // writes and one execution. Budget only the retries in this scenario.
  let rounds =
    list.fold(steps, 0, fn(total, step) {
      case step {
        DropAnswer -> total + 11 + 5
        CrashRead | CrashWrite -> total + 11 + 1
        Read | Write | Fail | Timeout -> total + 11
      }
    })
  let final = case last {
    KeepCalling -> 3
    Disconnect -> 4
    Finish -> 7
    LoseClaim -> 9
    Stop -> 13
  }
  let fuel = process.new_subject()
  process.send(fuel, rounds + final)
  let tick = fn() {
    let left = process.receive_forever(fuel)
    assert left > 0 as "turn exceeded its step bound"
    process.send(fuel, left - 1)
  }
  let trace = process.new_subject()
  let log = process.send(trace, _)
  let numbered = list.index_map(steps, fn(step, i) { #(i + 1, step) })
  let cuts =
    list.filter_map(numbered, fn(pair) {
      let #(n, step) = pair
      case step {
        DropAnswer -> Ok(support.assistant("", [call(step, n)]))
        CrashRead | CrashWrite -> Ok(support.result(int.to_string(n), "ok"))
        Read | Write | Fail | Timeout -> Error(Nil)
      }
    })
  let run = fn(entries, cut) {
    let saved = process.new_subject()
    let stop = process.new_subject()
    let ports = recording(steps, last, cut, tick, log, saved, stop)
    let result = loop.run_turn(ports, support.config(limit), entries)
    log(End(result.end))
    let journal = list.append(entries, support.drain(saved))
    assert result.entries == journal
    journal
  }
  let journal =
    list.fold(cuts, support.start("go"), fn(entries, cut) {
      run(entries, Some(cut))
    })
  let journal = run(journal, None)
  case last {
    Finish -> {
      // Reopening an already answered journal must not write or ask again.
      let _ = run(journal, None)
      Nil
    }
    Disconnect | Stop | LoseClaim | KeepCalling -> Nil
  }
  let _ = process.receive_forever(fuel)
  let events = support.drain(trace)
  let rest =
    list.fold(numbered, events, fn(events, pair) {
      let expected = round(pair.0, pair.1)
      let #(made, rest) = list.split(events, list.length(expected))
      assert made == expected
      rest
    })
  assert rest == ending(last, next)
}

fn recording(
  steps: List(Step),
  last: Last,
  cut: Option(Entry),
  tick: fn() -> Nil,
  log: fn(Event) -> Nil,
  saved: process.Subject(Entry),
  stop: process.Subject(Nil),
) -> loop.TurnPorts {
  let next = list.length(steps) + 1
  let quiet = fn() {
    tick()
    []
  }
  loop.turn_ports(
    complete: fn(request) {
      tick()
      let n = request.number
      log(Ask(n))
      let ask = fn(calls) { Ok(support.completion("", calls, domain.ToolUse)) }
      case list.drop(steps, n - 1) {
        [step, ..] -> ask([call(step, n)])
        [] ->
          case last {
            Disconnect -> Error(loop.unavailable())
            Finish -> Ok(support.stop("done"))
            Stop -> ask([call(Read, n), support.write_call("pending")])
            // Never give the loop a natural end, even past its configured limit.
            KeepCalling | LoseClaim -> ask([call(Write, n)])
          }
      }
    },
    record: fn(_, batch, _) {
      tick()
      let assert [entry] = batch
      case
        Some(entry) == cut,
        last == LoseClaim && entry == Dispatched(int.to_string(next))
      {
        True, _ -> {
          log(Reject(entry))
          Error(loop.unavailable())
        }
        _, True -> {
          log(Reject(entry))
          Error(loop.denied("claim_lost"))
        }
        _, _ -> {
          log(Save(entry))
          process.send(saved, entry)
          Ok(Nil)
        }
      }
    },
    execute: fn(calls) {
      tick()
      use tool <- list.map(calls)
      log(Run(tool.id))
      let assert Ok(n) = int.parse(tool.id)
      case list.drop(steps, n - 1) {
        [Fail, ..] -> loop.errored(tool.id, "failed")
        [Timeout, ..] -> loop.errored(tool.id, "timed out")
        [Read, ..]
        | [Write, ..]
        | [DropAnswer, ..]
        | [CrashRead, ..]
        | [CrashWrite, ..] -> loop.returned(tool.id, "ok")
        [] -> {
          case last {
            Stop -> process.send(stop, Nil)
            Finish | Disconnect | LoseClaim | KeepCalling -> Nil
          }
          loop.returned(tool.id, "ok")
        }
      }
    },
    control: fn() {
      tick()
      case process.receive(stop, 0) {
        Ok(Nil) -> loop.stop_turn()
        Error(Nil) -> loop.continue_turn()
      }
    },
    steering: fn() { Ok(quiet()) },
    steer_policy: domain.SkipBatches,
  )
}

fn round(n: Int, step: Step) -> List(Event) {
  let tool = call(step, n)
  let reply = support.assistant("", [tool])
  let lost = End(loop.TurnJournalLost(loop.unavailable()))
  let before = case step {
    DropAnswer -> [Ask(n), Reject(reply), lost]
    Read | Write | Fail | Timeout | CrashRead | CrashWrite -> []
  }
  let after = case step {
    CrashRead | CrashWrite -> [
      Reject(support.result(tool.id, "ok")),
      lost,
      Save(support.result(tool.id, domain.unknown_outcome_text)),
    ]
    Fail -> [Save(support.result(tool.id, "failed"))]
    Timeout -> [Save(support.result(tool.id, "timed out"))]
    Read | Write | DropAnswer -> [Save(support.result(tool.id, "ok"))]
  }
  list.append(before, [
    Ask(n),
    Save(reply),
    Save(Dispatched(tool.id)),
    Run(tool.id),
    ..after
  ])
}

fn ending(last: Last, n: Int) -> List(Event) {
  case last {
    KeepCalling -> [End(loop.TurnRequestLimitReached)]
    Disconnect -> [Ask(n), End(loop.TurnModelUnavailable)]
    Finish -> [
      Ask(n),
      Save(support.assistant("done", [])),
      End(loop.TurnFinished("done")),
      End(loop.TurnFinished("done")),
    ]
    LoseClaim -> [
      Ask(n),
      Save(support.assistant("", [call(Write, n)])),
      Reject(Dispatched(int.to_string(n))),
      End(loop.TurnJournalLost(loop.denied("claim_lost"))),
    ]
    Stop -> {
      let read = call(Read, n)
      [
        Ask(n),
        Save(support.assistant("", [read, support.write_call("pending")])),
        Save(Dispatched(read.id)),
        Run(read.id),
        Save(support.result(read.id, "ok")),
        // The only write allowed on seeing the stop pairs the pending call.
        Save(support.result("pending", domain.aborted_text)),
        End(loop.TurnStopped),
      ]
    }
  }
}
