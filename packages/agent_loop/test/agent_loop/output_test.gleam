//// Behaviour of parsing the final model text.

import agent_loop/compare_reports/output
import agent_loop/domain
import agent_loop/support
import gleam/json
import gleam/list
import gleam/string

fn parse(text: String) -> Result(domain.Answer, domain.Refusal) {
  output.parse(text, support.task())
}

fn checked(text: String) -> Result(domain.Answer, domain.Refusal) {
  case parse(text) {
    Ok(answer) ->
      case domain.check(answer) {
        Ok(Nil) -> Ok(answer)
        Error(refusal) -> Error(refusal)
      }
    Error(refusal) -> Error(refusal)
  }
}

fn first_changed(answer: domain.Answer) -> domain.Delta {
  let assert Ok(delta) =
    list.find(answer.deltas, fn(delta) {
      case delta {
        domain.Changed(..) -> True
        domain.Added(..) | domain.Removed(..) -> False
      }
    })
  delta
}

fn replace_changed(
  answer: domain.Answer,
  target: domain.Delta,
  replacement: domain.Delta,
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

fn bad_pointer(
  answer: domain.Answer,
  pointer: fn(String) -> String,
) -> domain.Answer {
  let target = first_changed(answer)
  let assert domain.Changed(
    store:,
    field:,
    before:,
    after:,
    difference:,
    percent:,
  ) = target
  replace_changed(
    answer,
    target,
    domain.Changed(
      store:,
      field:,
      before: domain.Citation(
        report: before.report,
        pointer: pointer(field),
        value: before.value,
      ),
      after:,
      difference:,
      percent:,
    ),
  )
}

pub fn not_json_test() -> Nil {
  assert parse("") == Error(domain.OutputNotJson)
  assert parse("I could not compare the reports.")
    == Error(domain.OutputNotJson)
  assert parse("{not json}") == Error(domain.OutputNotJson)
}

pub fn wrong_shape_test() -> Nil {
  assert parse("{\"deltas\":\"none\",\"aggregates\":[],\"draft\":\"\"}")
    == Error(domain.InvalidOutput)
  assert parse("{\"deltas\":[],\"aggregates\":[]}")
    == Error(domain.InvalidOutput)
}

pub fn unknown_kind_test() -> Nil {
  assert parse(
      "{\"deltas\":[{\"kind\":\"moved\",\"store\":\"a\",\"field\":\"b\"}],\"aggregates\":[],\"draft\":\"\"}",
    )
    == Error(domain.InvalidOutput)
}

pub fn zero_aggregates_test() -> Nil {
  let expected = support.expected_answer("draft")
  let text =
    support.document(
      support.deltas_part(expected),
      json.array(from: [], of: fn(value) { value }),
      expected.draft,
    )
  assert checked(text) == Error(domain.InvalidOutput)
}

pub fn two_aggregates_test() -> Nil {
  let expected = support.expected_answer("draft")
  let aggregate = support.aggregate_part(expected.total_sessions_delta)
  let text =
    support.document(
      support.deltas_part(expected),
      json.array(from: [aggregate, aggregate], of: fn(value) { value }),
      expected.draft,
    )
  assert checked(text) == Error(domain.InvalidOutput)
}

pub fn wrong_aggregate_name_test() -> Nil {
  let expected = support.expected_answer("draft")
  let aggregate = expected.total_sessions_delta
  let wrong =
    json.object([
      #("name", json.string("total_revenue_delta")),
      #("unit", json.string("sessions")),
      #("value_a", json.int(aggregate.value_a)),
      #("value_b", json.int(aggregate.value_b)),
      #("value", json.int(aggregate.difference)),
      #("delta_pct", json.float(aggregate.percent)),
    ])
  let text =
    support.document(
      support.deltas_part(expected),
      json.array(from: [wrong], of: fn(value) { value }),
      expected.draft,
    )
  assert checked(text) == Error(domain.InvalidOutput)
}

pub fn bad_pointer_other_field_test() -> Nil {
  let expected = support.expected_answer("draft")
  let text =
    support.answer_text(bad_pointer(expected, fn(_) { "/rows/0/sessions" }))
  assert checked(text) == Error(domain.InvalidOutput)
}

pub fn bad_pointer_leading_zero_test() -> Nil {
  let expected = support.expected_answer("draft")
  let text =
    support.answer_text(
      bad_pointer(expected, fn(field) { "/rows/00/" <> field }),
    )
  assert checked(text) == Error(domain.InvalidOutput)
}

pub fn bad_pointer_negative_test() -> Nil {
  let expected = support.expected_answer("draft")
  let text =
    support.answer_text(
      bad_pointer(expected, fn(field) { "/rows/-1/" <> field }),
    )
  assert checked(text) == Error(domain.InvalidOutput)
}

pub fn duplicate_delta_test() -> Nil {
  let expected = support.expected_answer("draft")
  let assert Ok(first) = list.first(expected.deltas)
  let answer =
    domain.Answer(
      deltas: [first, ..expected.deltas],
      total_sessions_delta: expected.total_sessions_delta,
      draft: expected.draft,
    )
  assert checked(support.answer_text(answer)) == Error(domain.InvalidOutput)
}

fn raw_delta(value: String) -> String {
  "{\"deltas\":[{\"kind\":\"added\",\"store\":\"aurora\","
  <> "\"field\":\"sessions\",\"path_b\":\"/rows/3/sessions\","
  <> "\"value_b\":"
  <> value
  <> "}],\"aggregates\":"
  <> json.to_string(support.aggregates_part(support.expected_answer("")))
  <> ",\"draft\":\"d\"}"
}

pub fn huge_int_test() -> Nil {
  assert parse(raw_delta(string.repeat("9", 400)))
    == Error(domain.InvalidOutput)
}

pub fn huge_float_test() -> Nil {
  assert parse(raw_delta("1e999")) == Error(domain.OutputNotJson)
}

fn int_percent_text(percent: Int) -> String {
  let expected = support.expected_answer("")
  let target = first_changed(expected)
  let assert domain.Changed(store:, field:, before:, after:, difference:, ..) =
    target
  let delta =
    json.object([
      #("kind", json.string("changed")),
      #("store", json.string(store)),
      #("field", json.string(field)),
      #("path_a", json.string(before.pointer)),
      #("path_b", json.string(after.pointer)),
      #("value_a", json.int(before.value)),
      #("value_b", json.int(after.value)),
      #("delta", json.int(difference)),
      #("delta_pct", json.int(percent)),
    ])
  support.document(
    json.array(from: [delta], of: fn(value) { value }),
    support.aggregates_part(expected),
    "d",
  )
}

pub fn int_percent_test() -> Nil {
  let assert Ok(answer) = parse(int_percent_text(8))
  let delta = first_changed(answer)
  let assert domain.Changed(percent:, ..) = delta
  assert percent == 8.0
}

pub fn zero_base_test() -> Nil {
  let delta =
    domain.Changed(
      store: "aurora",
      field: "sessions",
      before: domain.Citation(
        report: support.report_a_name,
        pointer: "/rows/0/sessions",
        value: 0,
      ),
      after: domain.Citation(
        report: support.report_b_name,
        pointer: "/rows/0/sessions",
        value: 5,
      ),
      difference: 5,
      percent: 0.0,
    )
  let answer =
    domain.Answer(
      deltas: [delta],
      total_sessions_delta: domain.Aggregate(
        value_a: 0,
        value_b: 5,
        difference: 5,
        percent: 0.0,
      ),
      draft: "d", cache: domain.no_cache)
  assert parse(support.answer_text(answer)) == Ok(answer)
  assert domain.check(answer) == Ok(Nil)
  let zero_percent =
    domain.Answer(
      deltas: [],
      total_sessions_delta: domain.Aggregate(
        value_a: 0,
        value_b: 0,
        difference: 0,
        percent: 1.0,
      ),
      draft: "d", cache: domain.no_cache)
  assert domain.check(zero_percent) == Error(domain.WrongArithmetic)
}

pub fn changed_without_a_change_test() -> Nil {
  let expected = support.expected_answer("draft")
  let target = first_changed(expected)
  let assert domain.Changed(store:, field:, before:, after:, ..) = target
  let same =
    domain.Changed(
      store:,
      field:,
      before:,
      after: domain.Citation(..after, value: before.value),
      difference: 0,
      percent: 0.0,
    )
  let answer = replace_changed(expected, target, same)
  assert checked(support.answer_text(answer)) == Error(domain.InvalidOutput)
}
