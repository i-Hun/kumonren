//// The journal of a comparison, and answers with one error each.

import agent_loop/compare_reports/handler
import agent_loop/compare_reports/prompt
import agent_loop/domain
import agent_loop/ports
import agent_loop/support
import gleam/int
import gleam/list
import gleam/option.{None}

/// The journal of a turn that made these calls and got these results.
pub fn turn(made: List(#(ports.ToolCall, String))) -> List(ports.Message) {
  let calls = list.map(made, fn(entry) { entry.0 })
  let results =
    list.map(made, fn(entry) { ports.ToolResult({ entry.0 }.id, entry.1, None) })
  list.append(prompt.messages(support.task()), [
    ports.Assistant("I will read.", "", calls),
    ..results
  ])
}

pub fn read_a() -> #(ports.ToolCall, String) {
  #(
    support.read_call("c1", support.report_a_name),
    support.report_text(support.report_a()),
  )
}

pub fn read_b() -> #(ports.ToolCall, String) {
  #(
    support.read_call("c2", support.report_b_name),
    support.report_text(support.report_b()),
  )
}

/// The final text of a turn that read both reports.
pub fn answered(text: String) -> Result(domain.Answer, domain.Refusal) {
  handler.handle(support.task(), turn([read_a(), read_b()]), text)
}

pub fn sessions_delta(answer: domain.Answer) -> domain.Delta {
  let assert Ok(delta) =
    list.find(answer.deltas, fn(delta) {
      case delta {
        domain.Changed(field: "sessions", ..) -> True
        domain.Changed(..) | domain.Added(..) | domain.Removed(..) -> False
      }
    })
  delta
}

pub fn with_delta(
  answer: domain.Answer,
  replacement: domain.Delta,
  target: domain.Delta,
) -> domain.Answer {
  domain.Answer(
    deltas: list.map(answer.deltas, fn(delta) {
      case delta == target {
        True -> replacement
        False -> delta
      }
    }),
    total_sessions_delta: answer.total_sessions_delta,
    draft: answer.draft, cache: domain.no_cache)
}

pub fn with_aggregate(
  answer: domain.Answer,
  aggregate: domain.Aggregate,
) -> domain.Answer {
  domain.Answer(
    deltas: answer.deltas,
    total_sessions_delta: aggregate,
    draft: answer.draft, cache: domain.no_cache)
}

/// Only the value moves. The difference still agrees with the percent and with
/// the aggregate, so no other rule can catch the error.
pub fn wrong_difference(answer: domain.Answer) -> domain.Answer {
  let target = sessions_delta(answer)
  let assert domain.Changed(
    store:,
    field:,
    before:,
    after:,
    difference:,
    percent:,
  ) = target
  let replacement =
    domain.Changed(
      store:,
      field:,
      before:,
      after: domain.Citation(..after, value: after.value + 1),
      difference:,
      percent:,
    )
  with_delta(answer, replacement, target)
}

pub fn wrong_percent(answer: domain.Answer) -> domain.Answer {
  let target = sessions_delta(answer)
  let assert domain.Changed(
    store:,
    field:,
    before:,
    after:,
    difference:,
    percent:,
  ) = target
  let replacement =
    domain.Changed(
      store:,
      field:,
      before:,
      after:,
      difference:,
      percent: percent +. 1.0,
    )
  with_delta(answer, replacement, target)
}

/// Only the value moves, for the same reason as in `wrong_difference`.
pub fn wrong_aggregate_difference(answer: domain.Answer) -> domain.Answer {
  let aggregate = answer.total_sessions_delta
  with_aggregate(
    answer,
    domain.Aggregate(
      value_a: aggregate.value_a,
      value_b: aggregate.value_b + 1,
      difference: aggregate.difference,
      percent: aggregate.percent,
    ),
  )
}

pub fn wrong_aggregate_percent(answer: domain.Answer) -> domain.Answer {
  let aggregate = answer.total_sessions_delta
  with_aggregate(
    answer,
    domain.Aggregate(
      value_a: aggregate.value_a,
      value_b: aggregate.value_b,
      difference: aggregate.difference,
      percent: aggregate.percent +. 1.0,
    ),
  )
}

pub fn disagreeing_delta(answer: domain.Answer) -> domain.Answer {
  let target = sessions_delta(answer)
  let assert domain.Changed(store:, field:, before:, ..) = target
  let replacement =
    domain.Changed(
      store:,
      field:,
      before:,
      after: domain.Citation(
        report: support.report_b_name,
        pointer: "/rows/4/sessions",
        value: before.value + 1,
      ),
      difference: 1,
      percent: 1.0 /. int.to_float(before.value) *. 100.0,
    )
  with_delta(answer, replacement, target)
}
