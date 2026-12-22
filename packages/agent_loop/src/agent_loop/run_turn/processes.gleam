//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük):
//// packages/agent/src/agent-loop.ts, commit 268d05b.
////
//// Run one batch of tool calls: one unlinked process per call, results in
//// call order, and a stop that kills whatever has not finished.

import agent_loop/ports
import agent_loop/run_turn/domain
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list

type Running {
  Running(
    index: Int,
    call_id: String,
    pid: process.Pid,
    monitor: process.Monitor,
    subject: process.Subject(#(Int, domain.ToolReport)),
  )
}

type Event {
  Done(index: Int, report: domain.ToolReport)
  ChildExit(pid: process.Pid)
  Ignored
}

/// `run_one` runs in its own process, so a crash or a slow call stays there.
/// `stop` is polled every `poll_ms`; once true, unfinished calls are killed and
/// reported as aborted, while finished ones keep their result.
pub fn execute(
  run_one: fn(ports.ToolCall) -> domain.ToolReport,
  stop: fn() -> Bool,
  poll_ms: Int,
) -> fn(List(ports.ToolCall)) -> List(domain.ToolReport) {
  fn(calls) {
    case stop() {
      True -> list.map(calls, fn(call: ports.ToolCall) { aborted(call.id) })
      False -> {
        let running =
          list.index_map(calls, fn(call, index) { start(run_one, call, index) })
        let selector = selector_for(running)
        collect(calls, selector, running, [], poll_ms, stop)
      }
    }
  }
}

fn start(
  run_one: fn(ports.ToolCall) -> domain.ToolReport,
  call: ports.ToolCall,
  index: Int,
) -> Running {
  let subject = process.new_subject()
  let pid =
    process.spawn_unlinked(fn() {
      let report = run_one(call)
      process.send(subject, #(index, report))
      Nil
    })
  Running(
    index: index,
    call_id: call.id,
    pid: pid,
    monitor: process.monitor(pid),
    subject: subject,
  )
}

fn selector_for(running: List(Running)) -> process.Selector(Event) {
  list.fold(running, process.new_selector(), fn(selector, run) {
    process.select_map(selector, run.subject, fn(message) {
      Done(message.0, message.1)
    })
  })
  |> process.select_monitors(fn(down) {
    case down {
      process.ProcessDown(_, pid, _) -> ChildExit(pid)
      process.PortDown(..) -> Ignored
    }
  })
}

fn collect(
  calls: List(ports.ToolCall),
  selector: process.Selector(Event),
  pending: List(Running),
  results: List(#(Int, domain.ToolReport)),
  poll_ms: Int,
  stop: fn() -> Bool,
) -> List(domain.ToolReport) {
  case pending {
    [] -> assemble(calls, results)
    _ ->
      case process.selector_receive(selector, poll_ms) {
        Error(Nil) ->
          case stop() {
            True -> terminate(calls, selector, pending, results, poll_ms)
            False -> collect(calls, selector, pending, results, poll_ms, stop)
          }
        Ok(Done(index, report)) ->
          case take_index(pending, index) {
            Ok(#(run, rest)) -> {
              process.demonitor_process(run.monitor)
              collect(
                calls,
                selector,
                rest,
                [#(index, report), ..results],
                poll_ms,
                stop,
              )
            }
            Error(_) ->
              collect(calls, selector, pending, results, poll_ms, stop)
          }
        Ok(ChildExit(pid)) ->
          case take_pid(pending, pid) {
            Ok(#(run, rest)) ->
              collect(
                calls,
                selector,
                rest,
                [
                  #(run.index, domain.Errored(run.call_id, crashed_text)),
                  ..results
                ],
                poll_ms,
                stop,
              )
            Error(_) ->
              collect(calls, selector, pending, results, poll_ms, stop)
          }
        Ok(Ignored) -> collect(calls, selector, pending, results, poll_ms, stop)
      }
  }
}

fn terminate(
  calls: List(ports.ToolCall),
  selector: process.Selector(Event),
  pending: List(Running),
  results: List(#(Int, domain.ToolReport)),
  poll_ms: Int,
) -> List(domain.ToolReport) {
  list.each(pending, fn(run) { process.kill(run.pid) })
  await(calls, selector, pending, results, poll_ms)
}

fn await(
  calls: List(ports.ToolCall),
  selector: process.Selector(Event),
  pending: List(Running),
  results: List(#(Int, domain.ToolReport)),
  poll_ms: Int,
) -> List(domain.ToolReport) {
  case pending {
    [] -> assemble(calls, results)
    _ ->
      case process.selector_receive(selector, int.max(poll_ms, 1)) {
        Error(Nil) -> await(calls, selector, pending, results, poll_ms)
        Ok(Done(index, report)) ->
          case take_index(pending, index) {
            Ok(#(run, rest)) -> {
              process.demonitor_process(run.monitor)
              await(
                calls,
                selector,
                rest,
                [#(index, report), ..results],
                poll_ms,
              )
            }
            Error(_) -> await(calls, selector, pending, results, poll_ms)
          }
        Ok(ChildExit(pid)) ->
          case take_pid(pending, pid) {
            Ok(#(run, rest)) ->
              await(
                calls,
                selector,
                rest,
                [#(run.index, aborted(run.call_id)), ..results],
                poll_ms,
              )
            Error(_) -> await(calls, selector, pending, results, poll_ms)
          }
        Ok(Ignored) -> await(calls, selector, pending, results, poll_ms)
      }
  }
}

fn assemble(
  calls: List(ports.ToolCall),
  results: List(#(Int, domain.ToolReport)),
) -> List(domain.ToolReport) {
  let found = dict.from_list(results)
  list.index_map(calls, fn(call, index) {
    case dict.get(found, index) {
      Ok(report) -> report
      Error(_) -> domain.Errored(call.id, domain.missing_report_text)
    }
  })
}

fn take_index(
  pending: List(Running),
  index: Int,
) -> Result(#(Running, List(Running)), Nil) {
  case list.find(pending, fn(run) { run.index == index }) {
    Ok(run) ->
      Ok(#(run, list.filter(pending, fn(item) { item.index != index })))
    Error(_) -> Error(Nil)
  }
}

fn take_pid(
  pending: List(Running),
  pid: process.Pid,
) -> Result(#(Running, List(Running)), Nil) {
  case list.find(pending, fn(run) { run.pid == pid }) {
    Ok(run) -> Ok(#(run, list.filter(pending, fn(item) { item.pid != pid })))
    Error(_) -> Error(Nil)
  }
}

fn aborted(call_id: String) -> domain.ToolReport {
  domain.Aborted(call_id)
}

const crashed_text = "инструмент упал в своём процессе"
