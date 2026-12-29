//// The task of comparing two reports: its prompt, its reads and its answer.
//// The loop that runs it is tested apart. No network, no database.

import agent_loop
import agent_loop/compare_reports/handler
import agent_loop/compare_reports/prompt
import agent_loop/domain
import agent_loop/ports
import agent_loop/script
import agent_loop/support
import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string

const first_draft = "Sessions rose in boreal."

fn expected_text() -> String {
  support.answer_text(support.expected_answer(first_draft))
}

pub fn a_good_answer_after_both_reads_test() -> Nil {
  assert script.answered(expected_text())
    == Ok(support.expected_answer(first_draft))
}

pub fn the_reads_may_come_in_two_replies_test() -> Nil {
  let #(a, content_a) = script.read_a()
  let #(b, content_b) = script.read_b()
  let messages = [
    ports.Assistant("Read A.", "", [a]),
    ports.ToolResult(a.id, content_a, None),
    ports.Assistant("Read B.", "", [b]),
    ports.ToolResult(b.id, content_b, None),
  ]
  assert handler.handle(support.task(), messages, expected_text())
    == Ok(support.expected_answer(first_draft))
}

pub fn prompt_has_no_report_content_test() -> Nil {
  let messages = agent_loop.messages_json(prompt.messages(support.task()))
  let tools = agent_loop.tools_json([agent_loop.report_tool(support.task())])
  assert string.contains(tools, "\"name\":\"atlas.read\"")
  assert string.contains(tools, support.report_a_name)
  assert string.contains(tools, support.report_b_name)
  assert string.contains(messages, support.report_a_name)
  assert string.contains(messages, support.report_b_name)
  use text <- list.each([messages, tools])
  assert list.all(support.stores(), fn(store) { !string.contains(text, store) })
  assert list.all(support.values(), fn(value) {
    !string.contains(text, int.to_string(value))
  })
}

pub fn fenced_output_answer_test() -> Nil {
  assert script.answered("```json\n" <> expected_text() <> "\n```")
    == Ok(support.expected_answer(first_draft))
}

pub fn multiline_draft_answer_test() -> Nil {
  let expected =
    support.expected_answer("Line one\nLine \"two\" with \\ slash.")
  assert script.answered(support.answer_text(expected)) == Ok(expected)
}

pub fn a_call_names_a_report_of_the_task_test() -> Nil {
  let requested = fn(arguments) {
    ports.ToolCall(id: "c1", name: domain.read_tool, arguments:)
    |> handler.requested(support.task(), _)
    |> result.map_error(handler.invalid_request_to_string)
  }
  assert requested("{\"report\":\"report-a\"}") == Ok("report-a")
  let assert Error("error: unknown report" <> _) =
    requested("{\"report\":\"nowhere\"}")
  use arguments <- list.each([
    "not json",
    "{\"report\":1}",
    "{\"another\":\"report-a\"}",
    "{\"report\":\"report-a\",\"extra\":1}",
    "{\"report\":\"report-a\",\"extra\":\"1\"}",
  ])
  let assert Error("error: the only argument" <> _) = requested(arguments)
}

/// Two equal reports have no citation that the hub could check, so an answer
/// without a read is refused here.
pub fn reports_not_read_test() -> Nil {
  let #(a, content) = script.read_a()
  let #(b, _) = script.read_b()
  let other = ports.ToolCall(b.id, "read_result", b.arguments)
  use made <- list.each([
    [],
    [#(a, content)],
    [#(a, content), #(b, "error: try_again")],
    [#(a, content), #(b, "исход неизвестен")],
    [#(a, content), #(other, content)],
  ])
  assert handler.handle(support.task(), script.turn(made), expected_text())
    == Error(domain.ReportsNotRead)
}

pub fn wrong_arithmetic_test() -> Nil {
  use break <- list.each([
    script.wrong_difference,
    script.wrong_percent,
    script.wrong_aggregate_difference,
    script.wrong_aggregate_percent,
    script.disagreeing_delta,
  ])
  let answer = break(support.expected_answer(first_draft))
  assert script.answered(support.answer_text(answer))
    == Error(domain.WrongArithmetic)
}

pub fn every_refusal_has_a_code_test() -> Nil {
  assert list.map(
      [
        domain.ReportsNotRead,
        domain.OutputNotJson,
        domain.OutputTooLong,
        domain.InvalidOutput,
        domain.WrongArithmetic,
      ],
      agent_loop.refusal_code,
    )
    == [
      "reports_not_read", "output_not_json", "output_too_long", "invalid_output",
      "wrong_arithmetic",
    ]
}
