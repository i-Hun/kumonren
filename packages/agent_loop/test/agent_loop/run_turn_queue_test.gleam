//// The changes of one reply form a queue: in order, one at a time, and nothing
//// after a failure or an unknown outcome.

import agent_loop/ports
import agent_loop/run_turn/domain
import agent_loop/run_turn_support as support
import agent_loop/sandbox_tools/handler as sandbox_handler
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/tools
import gleam/dict
import gleam/json
import gleam/list

pub fn changes_run_one_after_another_around_a_read_test() -> Nil {
  let calls = [support.write_call("w1"), support.read_call("r"), second()]
  let #(result, logs) = support.run(answering(calls))
  assert result.outcome == domain.Finished("done")
  assert support.executed(logs) == list.map(calls, fn(call) { [call] })
  assert support.contents_for(result.entries, "w2") == ["result:write"]
}

pub fn a_failed_change_stops_the_calls_after_it_test() -> Nil {
  let first = support.write_call("w1")
  let script = answering([first, support.read_call("r"), second()])
  let failing = fn(_) { [tools.Errored("w1", "no space left")] }
  let #(result, logs) = support.run(support.Script(..script, reports: failing))
  assert result.outcome == domain.Finished("done")
  assert support.executed(logs) == [[first]]
  assert !support.has_dispatched(result.entries, "w2")
  // One write holds the failure and what it stopped, so a restart finds both.
  assert list.contains(support.recorded(logs), [
    support.result("w1", "no space left"),
    support.result("r", domain.not_run_text),
    support.result("w2", domain.not_run_text),
  ])
}

pub fn a_change_with_bad_arguments_stops_the_calls_after_it_test() -> Nil {
  let bad = support.call("w1", support.write_tool, "not json")
  let #(result, logs) = support.run(answering([bad, second()]))
  assert support.executed(logs) == []
  assert support.contents_for(result.entries, "w2") == [domain.not_run_text]
}

pub fn a_failed_read_or_an_unknown_tool_does_not_stop_the_queue_test() -> Nil {
  let unknown = support.call("u", "nothing", "{}")
  let script = answering([support.read_call("r"), unknown, second()])
  let reports = fn(calls: List(ports.ToolCall)) {
    list.map(calls, fn(call) {
      case call.id {
        "r" -> tools.Errored("r", "no such file")
        id -> tools.Returned(id, "ok")
      }
    })
  }
  let #(result, _) = support.run(support.Script(..script, reports:))
  assert support.contents_for(result.entries, "w2") == ["ok"]
}

pub fn an_unknown_outcome_stops_the_queue_test() -> Nil {
  use report <- list.each([
    tools.Errored("r", tools.sandbox_unavailable_text),
    tools.Errored("r", domain.crashed_text),
    tools.Aborted("r"),
  ])
  let script = answering([support.read_call("r"), second()])
  let #(result, logs) =
    support.run(support.Script(..script, reports: fn(_) { [report] }))
  assert support.executed(logs) == [[support.read_call("r")]]
  assert support.contents_for(result.entries, "w2") == [domain.not_run_text]
}

/// The real `bash` tool in the loop: only a time-out stops what follows.
pub fn a_bash_exit_code_does_not_stop_the_queue_but_a_time_out_does_test() -> Nil {
  let after = fn(output) {
    let bash = fn(id) { support.call(id, "bash", "{\"command\":\"x\"}") }
    let script = answering([bash("b1"), bash("b2")])
    let fake = sandbox.Sandbox(run: fn(_, _) { Ok(output) })
    let config = domain.Config(..script.config, tools: sandbox_handler.tools())
    let reports = fn(calls) { list.map(calls, sandbox_handler.run(fake, _)) }
    let #(result, _) = support.run(support.Script(..script, config:, reports:))
    support.contents_for(result.entries, "b2")
  }
  assert after(sandbox.Output("no", 1, sandbox.Exited, sandbox.Whole))
    == ["no\n[exit code 1]"]
  assert after(sandbox.Output("half", 124, sandbox.TimedOut, sandbox.Whole))
    == [domain.not_run_text]
}

pub fn a_restart_between_two_changes_repeats_nothing_test() -> Nil {
  let calls = [support.write_call("w1"), second()]
  let saved =
    list.append(support.start("go"), [
      support.assistant("", calls),
      domain.Dispatched("w1"),
      support.result("w1", "written"),
    ])
  let #(result, logs) = support.run(resumed(saved))
  assert support.executed(logs) == [[second()]]
  assert support.contents_for(result.entries, "w1") == ["written"]
}

pub fn a_restart_during_a_change_runs_nothing_after_it_test() -> Nil {
  let calls = [support.write_call("w1"), second(), support.write_call("w3")]
  let saved =
    list.append(support.start("go"), [
      support.assistant("", calls),
      domain.Dispatched("w1"),
      support.result("w1", "written"),
      domain.Dispatched("w2"),
    ])
  let #(result, logs) = support.run(resumed(saved))
  assert result.outcome == domain.Finished("done")
  assert support.executed(logs) == []
  assert support.contents_for(result.entries, "w2")
    == [domain.unknown_outcome_text]
  assert support.contents_for(result.entries, "w3") == [domain.not_run_text]
}

pub fn stop_between_two_changes_aborts_the_second_test() -> Nil {
  let #(script, ran) =
    after_the_first(answering([support.write_call("w1"), second()]))
  let control = fn() {
    case ran.get() {
      SomethingRan -> domain.StopRequested
      NothingRan -> domain.Continue
    }
  }
  let #(result, logs) = support.run(support.Script(..script, control:))
  assert result.outcome == domain.Stopped
  assert support.executed(logs) == [[support.write_call("w1")]]
  assert support.contents_for(result.entries, "w2") == [domain.aborted_text]
}

pub fn pause_between_two_changes_keeps_the_second_for_later_test() -> Nil {
  let #(script, ran) =
    after_the_first(answering([support.write_call("w1"), second()]))
  let control = fn() {
    case ran.get() {
      SomethingRan -> domain.PauseRequested
      NothingRan -> domain.Continue
    }
  }
  let #(first, _) = support.run(support.Script(..script, control:))
  assert first.outcome == domain.Paused
  assert support.contents_for(first.entries, "w2") == []
  let #(_, logs) = support.run(resumed(first.entries))
  assert support.executed(logs) == [[second()]]
}

pub fn a_correction_between_two_changes_skips_the_second_test() -> Nil {
  let #(script, ran) =
    after_the_first(answering([support.write_call("w1"), second()]))
  let steering = fn() {
    case ran.get() {
      SomethingRan -> {
        ran.set(NothingRan)
        Ok([#(1, "not that")])
      }
      NothingRan -> Ok([])
    }
  }
  let #(result, logs) = support.run(support.Script(..script, steering:))
  assert support.executed(logs) == [[support.write_call("w1")]]
  assert support.contents_for(result.entries, "w2") == [domain.skipped_text]
}

pub fn the_request_limit_ends_the_turn_after_the_whole_queue_test() -> Nil {
  let script = answering([support.write_call("w1"), second()])
  let #(result, logs) =
    support.run(support.Script(..script, config: support.config(1)))
  assert result.outcome == domain.Failed(domain.TooManyRequests)
  assert list.length(support.executed(logs)) == 2
}

pub fn nothing_runs_after_a_held_call_before_it_is_decided_test() -> Nil {
  let send = support.call("s", "send", "{}")
  let script = with_send(answering([support.write_call("w1"), send, second()]))
  let waiting = fn(calls: List(ports.ToolCall)) {
    list.map(calls, fn(call) {
      case call.id {
        "s" -> tools.NeedsHuman("s")
        id -> tools.Returned(id, "ok")
      }
    })
  }
  let #(first, logs) = support.run(support.Script(..script, reports: waiting))
  assert first.outcome == domain.WaitingForHuman
  assert support.executed(logs) == [[support.write_call("w1")], [send]]
  assert support.contents_for(first.entries, "w2") == []

  let #(_, later) = support.run(with_send(resumed(first.entries)))
  assert support.executed(later) == [[send], [second()]]
}

fn second() -> ports.ToolCall {
  support.write_call("w2")
}

type Progress {
  NothingRan
  SomethingRan
}

/// The cell changes when a call has run.
fn after_the_first(
  script: support.Script,
) -> #(support.Script, support.Cell(Progress)) {
  let ran = support.cell(NothingRan)
  let reports = fn(calls) {
    ran.set(SomethingRan)
    script.reports(calls)
  }
  #(support.Script(..script, reports:), ran)
}

fn answering(calls: List(ports.ToolCall)) -> support.Script {
  support.Script(
    ..support.base(support.start("go")),
    replies: dict.from_list([
      #(1, Ok(support.completion("", calls, domain.ToolUse))),
      #(2, Ok(support.stop("done"))),
    ]),
  )
}

fn resumed(entries: List(domain.Entry)) -> support.Script {
  support.Script(
    ..support.base(entries),
    replies: dict.from_list([#(2, Ok(support.stop("done")))]),
  )
}

fn with_send(script: support.Script) -> support.Script {
  let send = tools.Tool("send", "Send.", json.object([]), tools.Recorded)
  let config =
    domain.Config(..script.config, tools: [send, ..script.config.tools])
  support.Script(..script, config:)
}
