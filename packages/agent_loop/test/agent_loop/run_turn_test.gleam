//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/agent/src/agent-loop.ts, commit 268d05b.
////
//// Behaviour of one turn: batches, steering, stop and the model.

import agent_loop/ports
import agent_loop/run_turn/domain
import agent_loop/run_turn_support as support
import agent_loop/tools
import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/string

pub fn fresh_turn_test() -> Nil {
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([#(1, Ok(support.stop("done")))]),
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Finished("done"),
    entries: entries,
  ) = result
  assert entries
    == list.append(support.start("go"), [support.assistant("done", [])])
  let assert [request] = support.requested(logs)
  assert request.number == 1
  assert request.max_output_tokens == 1024
}

pub fn denied_model_has_no_tools_and_no_retry_test() -> Nil {
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([#(1, Error(ports.Denied("budget_exhausted")))]),
      ),
    )
  let assert domain.RunResult(
    outcome: domain.BudgetExhausted("budget_exhausted"),
    entries: entries,
  ) = result
  assert entries == support.start("go")
  assert support.executed(logs) == []
  assert list.length(support.requested(logs)) == 1
}

pub fn spent_turn_money_is_an_exhausted_budget_test() -> Nil {
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([#(1, Error(ports.Denied("turn_limit_reached")))]),
      ),
    )
  assert result.outcome == domain.BudgetExhausted("turn_limit_reached")
  assert list.length(support.requested(logs)) == 1
}

pub fn a_spent_limit_of_whoever_pays_is_an_exhausted_budget_test() -> Nil {
  use code <- list.each([
    "person_limit_reached",
    "team_limit_reached",
    "key_limit_reached",
  ])
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([#(1, Error(ports.Denied(code)))]),
      ),
    )
  assert result.outcome == domain.BudgetExhausted(code)
  assert list.length(support.requested(logs)) == 1
}

pub fn a_context_over_the_limit_is_an_end_of_its_own_test() -> Nil {
  let #(result, _) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([#(1, Error(ports.Denied("context_too_large")))]),
      ),
    )
  assert result.outcome == domain.Failed(domain.ContextTooLarge)
}

pub fn steering_between_batches_skips_the_rest_test() -> Nil {
  let inbox = process.new_subject()
  let first = support.read_call("r1")
  let written = support.write_call("w1")
  let second = support.read_call("r2")
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(
            1,
            Ok(support.completion("", [first, written, second], domain.ToolUse)),
          ),
          #(2, Ok(support.stop("done"))),
        ]),
        reports: fn(_) {
          process.send(inbox, #(2, "new"))
          [tools.Returned("r1", "read")]
        },
        steering: fn() { Ok(support.drain(inbox)) },
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Finished("done"),
    entries: entries,
  ) = result
  assert support.executed(logs) == [[first]]
  assert support.contents_for(entries, "w1") == [domain.skipped_text]
  assert support.contents_for(entries, "r2") == [domain.skipped_text]
  assert !support.has_dispatched(entries, "w1")
  assert list.length(support.results(entries)) == 3
  let skipped = [
    support.result("w1", domain.skipped_text),
    support.result("r2", domain.skipped_text),
  ]
  assert list.contains(logs, support.Recorded(5, skipped, [#(2, "new")]))
  let assert [_, next] = support.requested(logs)
  assert next.number == 2
  assert list.last(next.messages) == Ok(ports.User("new"))
}

pub fn duplicate_ids_are_renamed_before_the_journal_test() -> Nil {
  let saved =
    list.append(support.start("go"), [
      support.assistant("old", [support.read_call("x")]),
      support.result("x", "old result"),
      domain.Said(ports.User("again")),
    ])
  let #(result, _logs) =
    support.run(
      support.Script(
        ..support.base(saved),
        replies: replies([
          #(
            2,
            Ok(support.completion(
              "reading",
              [support.read_call("x"), support.read_call("x")],
              domain.ToolUse,
            )),
          ),
          #(3, Ok(support.stop("done"))),
        ]),
      ),
    )
  let domain.RunResult(entries: entries, ..) = result
  let assert [_, first, second] = support.assistant_calls(entries)
  assert first.id != "x"
  assert second.id != first.id
  assert support.contents_for(entries, first.id) == ["result:read"]
  assert support.contents_for(entries, second.id) == ["result:read"]
}

pub fn every_call_gets_one_result_test() -> Nil {
  let valid = support.read_call("a")
  let unknown = support.call("b", "nope", "{}")
  let invalid = support.call("c", support.read_tool, "[]")
  let without_report = support.read_call("d")
  let calls = [valid, unknown, invalid, without_report]
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        reports: fn(_) { [tools.Returned("a", "A")] },
        replies: replies([
          #(1, Ok(support.completion("", calls, domain.ToolUse))),
          #(2, Ok(support.stop("done"))),
        ]),
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Finished("done"),
    entries: entries,
  ) = result
  assert support.executed(logs) == [[valid, without_report]]
  assert support.contents_for(entries, "a") == ["A"]
  assert support.contents_for(entries, "d") == [domain.missing_report_text]
  let assert [unknown_text] = support.contents_for(entries, "b")
  assert string.contains(unknown_text, support.read_tool)
  assert string.contains(unknown_text, support.write_tool)
  assert support.contents_for(entries, "c") == [domain.invalid_arguments_text]
  assert list.length(support.results(entries)) == 4
}

pub fn stop_between_batches_aborts_the_rest_test() -> Nil {
  let control = support.cell(0)
  let stop_before_write = fn() {
    let seen = control.get()
    control.set(seen + 1)
    case seen {
      // Both the model request and the read batch poll between checks.
      4 -> domain.StopRequested
      _ -> domain.Continue
    }
  }
  let read = support.read_call("r1")
  let written = support.write_call("w1")
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(1, Ok(support.completion("", [read, written], domain.ToolUse))),
        ]),
        control: stop_before_write,
      ),
    )
  let assert domain.RunResult(outcome: domain.Stopped, entries: entries) =
    result
  assert support.executed(logs) == [[read]]
  assert support.contents_for(entries, "w1") == [domain.aborted_text]
  assert !support.has_dispatched(entries, "w1")
  assert list.length(support.results(entries)) == 2
  assert list.length(support.requested(logs)) == 1
}

pub fn aborted_report_does_not_fail_the_turn_test() -> Nil {
  let call = support.read_call("r1")
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        reports: fn(_) { [tools.Aborted("r1")] },
        replies: replies([
          #(1, Ok(support.completion("", [call], domain.ToolUse))),
          #(2, Ok(support.stop("done"))),
        ]),
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Finished("done"),
    entries: entries,
  ) = result
  assert support.contents_for(entries, "r1") == [domain.aborted_text]
  assert list.length(support.requested(logs)) == 2
}

pub fn steering_after_a_saved_answer_continues_the_turn_test() -> Nil {
  let saved = list.append(support.start("go"), [support.assistant("done", [])])
  let inbox = process.new_subject()
  process.send(inbox, #(2, "more"))
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(saved),
        replies: replies([#(2, Ok(support.stop("done2")))]),
        steering: fn() { Ok(support.drain(inbox)) },
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Finished("done2"),
    entries: entries,
  ) = result
  assert entries
    == list.append(saved, [
      domain.Said(ports.User("more")),
      support.assistant("done2", []),
    ])
  let assert [request] = support.requested(logs)
  assert request.number == 2
}

pub fn steering_before_the_first_request_is_recorded_test() -> Nil {
  let inbox = process.new_subject()
  process.send(inbox, #(2, "hello"))
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([#(1, Ok(support.stop("done")))]),
        steering: fn() { Ok(support.drain(inbox)) },
      ),
    )
  let assert domain.RunResult(
    outcome: domain.Finished("done"),
    entries: entries,
  ) = result
  assert entries
    == list.append(support.start("go"), [
      domain.Said(ports.User("hello")),
      support.assistant("done", []),
    ])
  let assert [request] = support.requested(logs)
  assert list.last(request.messages) == Ok(ports.User("hello"))
}

pub fn request_limit_keeps_the_last_results_test() -> Nil {
  let call = support.read_call("r1")
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([
          #(1, Ok(support.completion("", [call], domain.ToolUse))),
        ]),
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

pub fn small_context_falls_back_to_the_floor_test() -> Nil {
  let tight =
    domain.Config(
      tools: support.tools(),
      request_limit: 5,
      context_window: 100,
      max_output_tokens: 4000,
    )
  let #(result, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([#(1, Ok(support.stop("done")))]),
        config: tight,
      ),
    )
  let assert domain.RunResult(outcome: domain.Finished("done"), ..) = result
  let assert [request] = support.requested(logs)
  assert request.max_output_tokens == 1024
}

pub fn the_floor_never_exceeds_the_configured_output_test() -> Nil {
  let tight =
    domain.Config(
      tools: support.tools(),
      request_limit: 5,
      context_window: 100,
      max_output_tokens: 300,
    )
  let #(_, logs) =
    support.run(
      support.Script(
        ..support.base(support.start("go")),
        replies: replies([#(1, Ok(support.stop("done")))]),
        config: tight,
      ),
    )
  let assert [request] = support.requested(logs)
  assert request.max_output_tokens == 300
}

fn replies(
  entries: List(#(Int, Result(domain.Completion, ports.PortError))),
) -> dict.Dict(Int, Result(domain.Completion, ports.PortError)) {
  dict.from_list(entries)
}
