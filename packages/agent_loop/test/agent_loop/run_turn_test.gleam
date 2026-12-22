//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük):
//// packages/agent/src/agent-loop.ts, commit 268d05b.
////
//// Behaviour of one turn: journal order, batches, steering, pause, resume.

import agent_loop/ports
import agent_loop/run_turn/domain
import agent_loop/run_turn_support as support
import gleam/dict
import gleam/list
import gleam/string

pub fn fresh_turn_test() {
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        replies: replies([#(1, Ok(support.stop("done")))]),
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done"), entries: entries) = result
  assert entries == list.append(support.start("go"), [support.assistant("done", [])])
  let assert [request] = support.requested(logs)
  assert request.number == 1
  assert request.max_output_tokens == 1024
}

pub fn record_failure_stops_everything_test() {
  let fails_on_assistant = fn(entries) {
    list.any(entries, fn(entry) {
      case entry {
        domain.Said(ports.Assistant(..)) -> True
        _ -> False
      }
    })
  }
  let call = support.read_call("r1")
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        replies:
          replies([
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

pub fn denied_model_has_no_tools_and_no_retry_test() {
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        replies: replies([#(1, Error(ports.Denied("budget_exhausted")))]),
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Failed(domain.ModelDenied("budget_exhausted")),
    entries: entries,
  ) = result
  assert entries == support.start("go")
  assert support.executed(logs) == []
  assert list.length(support.requested(logs)) == 1
}

pub fn resume_keeps_dispatched_effect_and_repeats_read_test() {
  let written = support.write_call("w1")
  let read = support.read_call("r1")
  let saved =
    list.append(support.start("go"), [
      support.assistant("", [written, read]),
      domain.Dispatched("w1"),
    ])
  let #(result, logs) =
    support.run(
      support.Script(..support.base(saved),
        replies: replies([#(2, Ok(support.stop("done")))]),
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done"), entries: entries) = result
  assert support.executed(logs) == [[read]]
  let assert [#(request)] = support.requested(logs)
  assert request.number == 2
  assert support.contents_for(entries, "w1") == [domain.unknown_outcome_text]
  assert support.contents_for(entries, "r1") == ["result:read"]
  assert support.has_dispatched(entries, "w1")
}

pub fn steering_between_batches_skips_the_rest_test() {
  let counter = support.cell(0)
  let steering = fn() {
    let seen = counter.get()
    counter.set(seen + 1)
    case seen {
      1 -> ["new"]
      _ -> []
    }
  }
  let first = support.read_call("r1")
  let written = support.write_call("w1")
  let second = support.read_call("r2")
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        replies:
          replies([
            #(1, Ok(support.completion("", [first, written, second], domain.ToolUse))),
            #(2, Ok(support.stop("done"))),
          ]),
        steering: steering,
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done"), entries: entries) = result
  assert support.executed(logs) == [[first]]
  assert support.contents_for(entries, "w1") == [domain.skipped_text]
  assert support.contents_for(entries, "r2") == [domain.skipped_text]
  assert !support.has_dispatched(entries, "w1")
  assert list.length(support.results(entries)) == 3
  assert support.requested(logs) |> list.map(fn(request) { request.number }) == [1, 2]
}

pub fn pause_then_continue_runs_the_unanswered_calls_test() {
  let control = support.cell(0)
  let pause_at_batch = fn() {
    let seen = control.get()
    control.set(seen + 1)
    case seen {
      1 -> domain.PauseRequested
      _ -> domain.Continue
    }
  }
  let calls = [support.read_call("r1"), support.read_call("r2")]
  let #(first_result, first_logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        replies:
          replies([#(1, Ok(support.completion("reading", calls, domain.ToolUse)))]),
        control: pause_at_batch,
      ),
    )
  let assert domain.RunResult(outcome: domain.Paused, entries: saved) = first_result
  assert support.executed(first_logs) == []

  let #(second_result, second_logs) =
    support.run(
      support.Script(..support.base(saved),
        replies: replies([#(2, Ok(support.stop("done")))]),
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done"), entries: entries) =
    second_result
  assert support.executed(second_logs) == [calls]
  assert support.contents_for(entries, "r1") == ["result:read"]
  assert support.contents_for(entries, "r2") == ["result:read"]
}

pub fn length_with_calls_is_not_executed_test() {
  let call = support.read_call("r1")
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        replies:
          replies([
            #(1, Ok(support.completion("cut", [call], domain.Length))),
            #(2, Ok(support.stop("done"))),
          ]),
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done"), entries: entries) = result
  assert support.executed(logs) == []
  assert support.contents_for(entries, "r1") == [domain.length_text]
  assert list.length(support.requested(logs)) == 2
}

pub fn duplicate_ids_are_renamed_before_the_journal_test() {
  let saved =
    list.append(support.start("go"), [
      support.assistant("old", [support.read_call("x")]),
      support.result("x", "old result"),
      domain.Said(ports.User("again")),
    ])
  let #(result, logs) =
    support.run(
      support.Script(..support.base(saved),
        replies:
          replies([
            #(
              2,
              Ok(
                support.completion(
                  "reading",
                  [support.read_call("x"), support.read_call("x")],
                  domain.ToolUse,
                ),
              ),
            ),
            #(3, Ok(support.stop("done"))),
          ]),
      ),
    )
  let assert domain.RunResult(entries: entries) = result
  let assert [_, first, second] = support.assistant_calls(entries)
  assert first.id != "x"
  assert second.id != first.id
  assert support.contents_for(entries, first.id) == ["result:read"]
  assert support.contents_for(entries, second.id) == ["result:read"]
}

pub fn every_call_gets_one_result_test() {
  let valid = support.read_call("a")
  let unknown = support.call("b", "nope", "{}")
  let invalid = support.call("c", support.read_tool, "[]")
  let without_report = support.read_call("d")
  let calls = [valid, unknown, invalid, without_report]
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        reports: fn(_) { [domain.Returned("a", "A")] },
        replies:
          replies([
            #(1, Ok(support.completion("", calls, domain.ToolUse))),
            #(2, Ok(support.stop("done"))),
          ]),
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done"), entries: entries) = result
  assert support.executed(logs) == [[valid, without_report]]
  assert support.contents_for(entries, "a") == ["A"]
  assert support.contents_for(entries, "d") == [domain.missing_report_text]
  let assert [unknown_text] = support.contents_for(entries, "b")
  assert string.contains(unknown_text, support.read_tool)
  assert string.contains(unknown_text, support.write_tool)
  assert support.contents_for(entries, "c") == [domain.invalid_arguments_text]
  assert list.length(support.results(entries)) == 4
}

pub fn stop_between_batches_aborts_the_rest_test() {
  let control = support.cell(0)
  let stop_before_write = fn() {
    let seen = control.get()
    control.set(seen + 1)
    case seen {
      2 -> domain.StopRequested
      _ -> domain.Continue
    }
  }
  let read = support.read_call("r1")
  let written = support.write_call("w1")
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        replies:
          replies([
            #(1, Ok(support.completion("", [read, written], domain.ToolUse))),
          ]),
        control: stop_before_write,
      ),
    )
  let assert domain.RunResult(outcome: domain.Stopped, entries: entries) = result
  assert support.executed(logs) == [[read]]
  assert support.contents_for(entries, "w1") == [domain.aborted_text]
  assert !support.has_dispatched(entries, "w1")
  assert list.length(support.results(entries)) == 2
  assert list.length(support.requested(logs)) == 1
}

pub fn aborted_report_does_not_fail_the_turn_test() {
  let call = support.read_call("r1")
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        reports: fn(_) { [domain.Aborted("r1")] },
        replies:
          replies([
            #(1, Ok(support.completion("", [call], domain.ToolUse))),
            #(2, Ok(support.stop("done"))),
          ]),
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done"), entries: entries) = result
  assert support.contents_for(entries, "r1") == [domain.aborted_text]
  assert list.length(support.requested(logs)) == 2
}

pub fn finished_transcript_asks_no_model_test() {
  let saved = list.append(support.start("go"), [support.assistant("done", [])])
  let #(result, logs) = support.run(support.base(saved))
  let assert domain.RunResult(outcome: domain.Finished("done"), entries: entries) = result
  assert entries == saved
  assert support.requested(logs) == []
}

pub fn follow_up_opens_the_next_request_test() {
  let saved = list.append(support.start("go"), [support.assistant("done", [])])
  let counter = support.cell(0)
  let follow_up = fn() {
    let seen = counter.get()
    counter.set(seen + 1)
    case seen {
      0 -> ["more"]
      _ -> []
    }
  }
  let #(result, logs) =
    support.run(
      support.Script(..support.base(saved),
        replies: replies([#(2, Ok(support.stop("done2")))]),
        follow_up: follow_up,
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done2"), entries: entries) = result
  assert support.contents_for(entries, "r1") == []
  assert entries
    == list.append(saved, [
      domain.Said(ports.User("more")),
      support.assistant("done2", []),
    ])
  let assert [#(request)] = support.requested(logs)
  assert request.number == 2
}

pub fn steering_before_the_first_request_is_recorded_test() {
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        replies: replies([#(1, Ok(support.stop("done")))]),
        steering: fn() { ["hello"] },
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done"), entries: entries) = result
  assert entries
    == list.append(support.start("go"), [
      domain.Said(ports.User("hello")),
      support.assistant("done", []),
    ])
  assert list.length(support.requested(logs)) == 1
}

pub fn request_limit_keeps_the_last_results_test() {
  let call = support.read_call("r1")
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        replies:
          replies([#(1, Ok(support.completion("", [call], domain.ToolUse)))]),
        config: support.config(1),
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Failed(domain.TooManyRequests),
    entries: entries,
  ) = result
  assert support.executed(logs) == [[call]]
  assert support.contents_for(entries, "r1") == ["result:read"]
  assert list.length(support.requested(logs)) == 1
}

pub fn small_context_falls_back_to_the_floor_test() {
  let tight =
    domain.Config(
      tools: support.tools(),
      request_limit: 5,
      context_window: 100,
      max_output_tokens: 4000,
    )
  let #(result, logs) =
    support.run(
      support.Script(..support.base(support.start("go")),
        replies: replies([#(1, Ok(support.stop("done")))]),
        config: tight,
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done"), ..) = result
  let assert [request] = support.requested(logs)
  assert request.max_output_tokens == 1024
}

fn replies(
  entries: List(#(Int, Result(domain.Completion, ports.PortError))),
) -> dict.Dict(Int, Result(domain.Completion, ports.PortError)) {
  dict.from_list(entries)
}
