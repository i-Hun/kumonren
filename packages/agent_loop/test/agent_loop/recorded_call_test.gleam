//// A call of a recorded tool is looked up on resume, never guessed: it runs
//// again, and no correction makes the loop skip it.

import agent_loop.{type TurnEntry}
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{None, Some}

const call_id = "c1"

fn send_call() -> agent_loop.ToolCall {
  agent_loop.tool_call(
    id: call_id,
    name: "send",
    arguments: "{\"text\":\"hi\"}",
  )
}

fn asked() -> List(TurnEntry) {
  [
    agent_loop.said(agent_loop.user_message("send it")),
    agent_loop.said(agent_loop.assistant_message("", "", [send_call()])),
  ]
}

fn run(
  make: fn(String, String, json.Json) -> agent_loop.TurnTool,
  entries: List(TurnEntry),
  report: agent_loop.ToolReport,
  corrections: List(#(Int, String)),
) -> #(agent_loop.TurnResult, List(agent_loop.ToolCall), List(TurnEntry)) {
  let executed = process.new_subject()
  let written: Subject(TurnEntry) = process.new_subject()
  let ports =
    agent_loop.turn_ports(
      complete: fn(_) {
        Ok(agent_loop.completion("done", "", [], agent_loop.stopped))
      },
      record: fn(_, entries, _) {
        list.each(entries, process.send(written, _))
        Ok(Nil)
      },
      execute: fn(calls) {
        list.each(calls, process.send(executed, _))
        [report]
      },
      control: agent_loop.continue_turn,
      steering: fn() { Ok(corrections) },
      steer_policy: agent_loop.skip_batches,
    )
  let config =
    agent_loop.turn_config(
      tools: [make("send", "Send.", json.object([]))],
      request_limit: 1,
      context_window: 0,
      max_output_tokens: 0,
    )
  let result = agent_loop.run_turn(ports, config, entries)
  #(result, drain(executed), drain(written))
}

fn drain(subject: Subject(a)) -> List(a) {
  case process.receive(subject, within: 0) {
    Ok(value) -> [value, ..drain(subject)]
    Error(Nil) -> []
  }
}

pub fn a_started_recorded_call_runs_again_without_a_second_mark_test() -> Nil {
  let started = list.append(asked(), [agent_loop.dispatched(call_id)])
  let report = agent_loop.returned(call_id, "sent")
  let #(_, executed, written) =
    run(agent_loop.recorded_tool, started, report, [])
  assert executed == [send_call()]
  assert list.first(written)
    == Ok(
      agent_loop.said(agent_loop.tool_result_message(call_id, "sent", None)),
    )
  assert !list.contains(written, agent_loop.dispatched(call_id))
}

pub fn a_shown_image_is_recorded_with_its_result_test() -> Nil {
  let report = agent_loop.showed(call_id, "a.png", "name")
  let #(_, _, written) = run(agent_loop.shared_tool, asked(), report, [])
  assert list.contains(
    written,
    agent_loop.said(agent_loop.tool_result_message(
      call_id,
      "a.png",
      Some("name"),
    )),
  )
  assert agent_loop.report_outcome(report) == "returned"
}

pub fn a_started_exclusive_call_is_still_not_run_again_test() -> Nil {
  let started = list.append(asked(), [agent_loop.dispatched(call_id)])
  let report = agent_loop.returned(call_id, "sent")
  let #(_, executed, _) = run(agent_loop.exclusive_tool, started, report, [])
  assert executed == []
}

pub fn a_call_held_again_after_a_start_mark_waits_test() -> Nil {
  let started = list.append(asked(), [agent_loop.dispatched(call_id)])
  let report = agent_loop.needs_human(call_id)
  let #(result, _, written) = run(agent_loop.recorded_tool, started, report, [])
  assert result.end == agent_loop.TurnWaitingForHuman
  assert written == [agent_loop.held(call_id)]
}

pub fn a_correction_does_not_skip_a_held_call_test() -> Nil {
  let held =
    list.append(asked(), [
      agent_loop.dispatched(call_id),
      agent_loop.held(call_id),
    ])
  let report = agent_loop.returned(call_id, "sent")
  let #(_, executed, written) =
    run(agent_loop.recorded_tool, held, report, [#(2, "wait")])
  assert executed == [send_call()]
  assert list.take(written, 2)
    == [
      agent_loop.dispatched(call_id),
      agent_loop.said(agent_loop.tool_result_message(call_id, "sent", None)),
    ]
}

pub fn a_correction_skips_a_recorded_call_that_never_started_test() -> Nil {
  let report = agent_loop.returned(call_id, "sent")
  let #(_, executed, _) =
    run(agent_loop.recorded_tool, asked(), report, [#(2, "wait")])
  assert executed == []
}
