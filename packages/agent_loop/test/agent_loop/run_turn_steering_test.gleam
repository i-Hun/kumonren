import agent_loop/ports
import agent_loop/run_turn/domain
import agent_loop/run_turn_support as support
import agent_loop/tools
import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{None}

fn pending(calls: List(ports.ToolCall)) -> support.Script {
  let saved = list.append(support.start("go"), [support.assistant("", calls)])
  support.Script(
    ..support.base(saved),
    replies: dict.from_list([#(2, Ok(support.stop("done")))]),
  )
}

const interruptions = [
  #(domain.StopRequested, domain.Stopped),
  #(domain.PauseRequested, domain.Paused),
]

fn interrupt_poll(
  script: support.Script,
  command: domain.Control,
  corrections: List(#(Int, String)),
) -> #(domain.RunResult, List(support.Log)) {
  let signal = support.cell(domain.Continue)
  support.run(
    support.Script(..script, control: signal.get, steering: fn() {
      signal.set(command)
      Ok(corrections)
    }),
  )
}

pub fn control_during_a_poll_prevents_the_model_request_test() -> Nil {
  use #(command, outcome) <- list.each(interruptions)
  use corrections <- list.each([[], [#(2, "change")]])
  use steer_policy <- list.each([domain.SkipBatches, domain.FinishBatches])
  let entries = support.start("go")
  let script = support.Script(..support.base(entries), steer_policy:)
  let #(result, logs) = interrupt_poll(script, command, corrections)
  assert result.outcome == outcome
  assert result.entries == entries
  assert support.recorded(logs) == []
  assert support.requested(logs) == []
}

pub fn control_during_a_poll_prevents_dispatch_and_skip_test() -> Nil {
  use #(command, outcome) <- list.each(interruptions)
  use corrections <- list.each([[], [#(2, "change")]])
  let script = pending([support.read_call("r"), support.write_call("w")])
  let #(result, logs) = interrupt_poll(script, command, corrections)
  assert result.outcome == outcome
  assert support.executed(logs) == []
  assert support.requested(logs) == []
  case command {
    domain.StopRequested -> {
      let aborted = [
        support.result("r", domain.aborted_text),
        support.result("w", domain.aborted_text),
      ]
      assert result.entries == list.append(script.entries, aborted)
      assert support.recorded(logs) == [aborted]
    }
    domain.Continue | domain.PauseRequested -> {
      assert result.entries == script.entries
      assert support.recorded(logs) == []
    }
  }
}

pub fn control_during_a_correction_write_preserves_only_the_commit_test() -> Nil {
  use #(command, outcome) <- list.each(interruptions)
  let skipped = [support.result("w", domain.skipped_text)]
  use #(script, results) <- list.each([
    #(support.base(support.start("go")), []),
    #(pending([]), []),
    #(pending([support.write_call("w")]), skipped),
  ])
  let signal = support.cell(domain.Continue)
  let corrections = [#(2, "change")]
  let #(result, logs) =
    support.run(
      support.Script(
        ..script,
        control: signal.get,
        steering: fn() { Ok(corrections) },
        fail_record: fn(_) {
          signal.set(command)
          False
        },
      ),
    )
  assert result.outcome == outcome
  assert support.executed(logs) == []
  assert support.requested(logs) == []
  let batch = list.append(results, [domain.Said(ports.User("change"))])
  assert result.entries == list.append(script.entries, batch)
  assert support.recorded(logs) == [results]
  assert list.contains(
    logs,
    support.Recorded(list.length(script.entries), results, corrections),
  )
}

pub fn recovery_preserves_unknown_results_and_stops_the_queue_test() -> Nil {
  let script = pending([support.read_call("r"), support.write_call("w")])
  let saved = list.append(script.entries, [domain.Dispatched("r")])
  let inbox = process.new_subject()
  process.send(inbox, #(4, "do not write"))
  let #(result, logs) =
    support.run(
      support.Script(..script, entries: saved, steering: fn() {
        Ok(support.drain(inbox))
      }),
    )
  assert result.outcome == domain.Finished("done")
  assert support.executed(logs) == []
  let assert [request] = support.requested(logs)
  assert list.drop(request.messages, 3)
    == [
      ports.ToolResult("r", domain.unknown_outcome_text, None),
      ports.ToolResult("w", domain.not_run_text, None),
      ports.User("do not write"),
    ]
}

pub fn a_failed_steering_read_cannot_authorize_a_write_test() -> Nil {
  let script = pending([support.write_call("w")])
  let #(result, logs) =
    support.run(
      support.Script(..script, steering: fn() { Error(ports.Unavailable) }),
    )
  assert result.outcome == domain.JournalLost(ports.Unavailable)
  assert result.entries == script.entries
  assert support.executed(logs) == []
}

pub fn a_lost_correction_record_leaves_the_call_pending_test() -> Nil {
  let script = pending([support.write_call("w")])
  let #(result, logs) =
    support.run(
      support.Script(
        ..script,
        steering: fn() { Ok([#(2, "stop writing")]) },
        fail_record: fn(entries) {
          list.contains(entries, support.result("w", domain.skipped_text))
        },
      ),
    )
  assert result.outcome == domain.JournalLost(ports.Unavailable)
  assert result.entries == script.entries
  assert support.executed(logs) == []
  assert support.requested(logs) == []
}

pub fn finish_waits_for_all_batches_of_a_reply_test() -> Nil {
  let first = support.read_call("first")
  let write = support.write_call("write")
  let extra = support.write_call("extra")
  let last = support.read_call("last")
  let calls = [first, write, extra, last]
  let script = support.base(support.start("go"))
  let inbox = process.new_subject()
  let #(result, logs) =
    support.run(
      support.Script(
        ..script,
        steer_policy: domain.FinishBatches,
        replies: dict.from_list([
          #(1, Ok(support.completion("", calls, domain.ToolUse))),
          #(2, Ok(support.stop("done"))),
        ]),
        reports: fn(batch) {
          case batch {
            [ports.ToolCall(id: "first", ..)] ->
              process.send(inbox, #(2, "new"))
            _ -> Nil
          }
          script.reports(batch)
        },
        steering: fn() { Ok(support.drain(inbox)) },
      ),
    )
  assert result.outcome == domain.Finished("done")
  assert support.executed(logs) == [[first], [write], [extra], [last]]
  let assert [_, request] = support.requested(logs)
  assert list.drop(request.messages, 3)
    == [
      ports.ToolResult("first", "result:read", None),
      ports.ToolResult("write", "result:write", None),
      ports.ToolResult("extra", "result:write", None),
      ports.ToolResult("last", "result:read", None),
      ports.User("new"),
    ]
}

fn finish_until(control: domain.Control) -> domain.RunResult {
  let read = support.read_call("r")
  let write = support.write_call("w")
  let script = pending([read, write])
  let signal = process.new_subject()
  let #(result, logs) =
    support.run(
      support.Script(
        ..script,
        steer_policy: domain.FinishBatches,
        reports: fn(calls) {
          process.send(signal, control)
          script.reports(calls)
        },
        control: fn() {
          case process.receive(signal, 0) {
            Ok(command) -> command
            Error(_) -> domain.Continue
          }
        },
        steering: fn() { Ok([#(2, "new")]) },
      ),
    )
  assert support.executed(logs) == [[read]]
  assert support.controlled(logs) == [domain.Continue, control]
  assert !list.contains(logs, support.SteeringRead)
  assert support.requested(logs) == []
  result
}

pub fn stop_under_finish_aborts_the_remaining_batch_test() -> Nil {
  let result = finish_until(domain.StopRequested)
  assert result.outcome == domain.Stopped
  assert support.contents_for(result.entries, "w") == [domain.aborted_text]
}

pub fn pause_under_finish_keeps_the_remaining_batch_pending_test() -> Nil {
  let result = finish_until(domain.PauseRequested)
  assert result.outcome == domain.Paused
  assert support.contents_for(result.entries, "w") == []
}

pub fn finish_does_not_cross_a_human_wait_test() -> Nil {
  let write = support.write_call("w")
  let script = pending([write, support.read_call("r")])
  let #(result, logs) =
    support.run(
      support.Script(
        ..script,
        steer_policy: domain.FinishBatches,
        steering: fn() { Ok([#(2, "new")]) },
        reports: fn(_) { [tools.NeedsHuman("w")] },
      ),
    )
  assert result.outcome == domain.WaitingForHuman
  assert list.last(result.entries) == Ok(domain.Held("w"))
  assert support.executed(logs) == [[write]]
  assert !list.contains(logs, support.SteeringRead)
  assert support.requested(logs) == []
}
