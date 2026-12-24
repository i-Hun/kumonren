//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/agent/src/agent-loop.ts, commit 268d05b.
////
//// Journal order: what survives a lost record, a restart and a wait.

import agent_loop/ports
import agent_loop/run_turn/domain
import agent_loop/run_turn_support as support
import agent_loop/tools
import gleam/dict
import gleam/list
import gleam/option.{None}

pub fn record_failure_stops_everything_test() -> Nil {
  let fails_on_assistant = fn(entries) {
    list.any(entries, fn(entry) {
      case entry {
        domain.Said(ports.Assistant(..)) -> True
        domain.Said(ports.System(_))
        | domain.Said(ports.User(_))
        | domain.Said(ports.ToolResult(..))
        | domain.Dispatched(_)
        | domain.Held(_) -> False
      }
    })
  }
  let call = support.read_call("r1")
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(1, Ok(support.completion("reading", [call], domain.ToolUse))),
        ]),
        fail_record: fails_on_assistant,
      ),
    )
  let assert domain.RunResult(
    outcome: domain.JournalLost(ports.Unavailable),
    entries: entries,
  ) = result
  assert entries == support.start("go")
  assert support.executed(logs) == []
  assert list.length(support.requested(logs)) == 1
}

pub fn resume_repeats_no_started_call_and_runs_unstarted_test() -> Nil {
  let written = support.write_call("w1")
  let started = support.read_call("r1")
  let unstarted = support.read_call("r2")
  let saved =
    list.append(support.start("go"), [
      support.assistant("", [written, started, unstarted]),
      domain.Dispatched("w1"),
      domain.Dispatched("r1"),
    ])
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(saved),
        replies: replies([#(2, Ok(support.stop("done")))]),
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Finished("done"),
    entries: entries,
  ) = result
  assert support.executed(logs) == [[unstarted]]
  assert support.contents_for(entries, "w1") == [domain.unknown_outcome_text]
  assert support.contents_for(entries, "r1") == [domain.unknown_outcome_text]
  assert support.contents_for(entries, "r2") == ["result:read"]
}

pub fn every_started_call_is_marked_before_its_batch_test() -> Nil {
  let calls = [support.read_call("r1"), support.read_call("r2")]
  let #(_, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(1, Ok(support.completion("", calls, domain.ToolUse))),
          #(2, Ok(support.stop("done"))),
        ]),
      ),
    )
  let before =
    list.take_while(logs, fn(log) {
      case log {
        support.Executed(_) -> False
        support.Requested(_)
        | support.Recorded(..)
        | support.Controlled(_)
        | support.SteeringRead -> True
      }
    })
  let marked = list.flatten(support.recorded(before))
  assert support.has_dispatched(marked, "r1")
  assert support.has_dispatched(marked, "r2")
}

pub fn lost_dispatch_marker_stops_the_effect_test() -> Nil {
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(
            1,
            Ok(support.completion(
              "",
              [support.write_call("w1")],
              domain.ToolUse,
            )),
          ),
        ]),
        fail_record: fn(entries) {
          list.contains(entries, domain.Dispatched("w1"))
        },
      ),
    )
  let assert domain.RunResult(outcome: domain.JournalLost(_), ..) = result
  assert support.executed(logs) == []
  assert list.length(support.requested(logs)) == 1
}

pub fn one_effect_per_model_answer_test() -> Nil {
  let first = support.write_call("w1")
  let second = support.write_call("w2")
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(1, Ok(support.completion("", [first, second], domain.ToolUse))),
          #(2, Ok(support.stop("done"))),
        ]),
      ),
    )
  let domain.RunResult(entries: entries, ..) = result
  assert support.executed(logs) == [[first]]
  assert support.contents_for(entries, "w2") == [domain.effect_limit_text]
  assert !support.has_dispatched(entries, "w2")
}

pub fn waiting_for_human_ends_the_turn_and_resumes_the_call_test() -> Nil {
  let call = support.write_call("w1")
  let #(first, _) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(1, Ok(support.completion("", [call], domain.ToolUse))),
        ]),
        reports: fn(_) { [tools.NeedsHuman("w1")] },
      ),
    )
  let assert domain.RunResult(outcome: domain.WaitingForHuman, entries: saved) =
    first
  assert support.results(saved) == []

  let #(second, logs) =
    support.run(
      support.Script(
        ..support.base(saved),
        replies: replies([#(2, Ok(support.stop("done")))]),
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Finished("done"),
    entries: entries,
  ) = second
  assert support.executed(logs) == [[call]]
  assert support.contents_for(entries, "w1") == ["result:write"]
}

pub fn results_follow_their_answer_when_a_message_came_during_a_wait_test() -> Nil {
  let calls = [support.read_call("r1"), support.write_call("w1")]
  let saved =
    list.append(support.start("go"), [
      support.assistant("", calls),
      domain.Dispatched("r1"),
      support.result("r1", "read before"),
      domain.Dispatched("w1"),
      domain.Held("w1"),
      domain.Said(ports.User("new")),
    ])
  let #(_, logs) =
    support.run(
      support.Script(
        ..support.base(saved),
        replies: replies([#(2, Ok(support.stop("done")))]),
      ),
    )
  let assert [request] = support.requested(logs)
  assert request.messages
    == [
      ports.System("You are a test agent."),
      ports.User("go"),
      ports.Assistant("", "", calls),
      ports.ToolResult("r1", "read before", None),
      ports.ToolResult("w1", "result:write", None),
      ports.User("new"),
    ]
}

pub fn cut_answer_is_journaled_with_its_results_test() -> Nil {
  let #(_, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(
            1,
            Ok(support.completion(
              "cut",
              [support.write_call("w1")],
              domain.Length,
            )),
          ),
          #(2, Ok(support.stop("done"))),
        ]),
      ),
    )
  let assert [first, ..] = support.recorded(logs)
  assert first
    == [
      support.assistant("cut", [support.write_call("w1")]),
      support.result("w1", domain.length_text),
    ]
}

pub fn pause_then_continue_runs_the_unanswered_calls_test() -> Nil {
  let control = support.cell(0)
  let pause_at_batch = fn() {
    let seen = control.get()
    control.set(seen + 1)
    case seen {
      // The first request checks control on both sides of its poll.
      2 -> domain.PauseRequested
      _ -> domain.Continue
    }
  }
  let calls = [support.read_call("r1"), support.read_call("r2")]
  let #(first_result, first_logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(1, Ok(support.completion("reading", calls, domain.ToolUse))),
        ]),
        control: pause_at_batch,
      ),
    )
  let assert domain.RunResult(outcome: domain.Paused, entries: saved) =
    first_result
  assert support.executed(first_logs) == []

  let #(second_result, second_logs) =
    support.run(
      support.Script(
        ..support.base(saved),
        replies: replies([#(2, Ok(support.stop("done")))]),
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Finished("done"),
    entries: entries,
  ) = second_result
  assert support.executed(second_logs) == [calls]
  assert support.contents_for(entries, "r1") == ["result:read"]
  assert support.contents_for(entries, "r2") == ["result:read"]
}

pub fn length_with_calls_is_not_executed_test() -> Nil {
  let call = support.read_call("r1")
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(1, Ok(support.completion("cut", [call], domain.Length))),
          #(2, Ok(support.stop("done"))),
        ]),
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Finished("done"),
    entries: entries,
  ) = result
  assert support.executed(logs) == []
  assert support.contents_for(entries, "r1") == [domain.length_text]
  assert list.length(support.requested(logs)) == 2
}

pub fn finished_transcript_asks_no_model_test() -> Nil {
  let saved = list.append(support.start("go"), [support.assistant("done", [])])
  let #(result, logs) = support.run(support.base(saved))
  let assert domain.RunResult(
    outcome: domain.Finished("done"),
    entries: entries,
  ) = result
  assert entries == saved
  assert support.requested(logs) == []
}

fn replies(
  entries: List(#(Int, Result(domain.Completion, ports.PortError))),
) -> dict.Dict(Int, Result(domain.Completion, ports.PortError)) {
  dict.from_list(entries)
}
