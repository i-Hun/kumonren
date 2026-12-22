//// Checks of answers that the loop must accept or refuse.

import agent_loop/compare_reports/output
import agent_loop/domain
import agent_loop/ports
import agent_loop/script
import agent_loop/support
import gleam/float
import gleam/int
import gleam/json
import gleam/list
import gleam/string

const draft = "check"

fn first_changed(answer: domain.Answer) -> domain.Delta {
  let assert Ok(delta) =
    list.find(answer.deltas, fn(delta) {
      case delta {
        domain.Changed(..) -> True
        _ -> False
      }
    })
  delta
}

fn first_added(answer: domain.Answer) -> domain.Delta {
  let assert Ok(delta) =
    list.find(answer.deltas, fn(delta) {
      case delta {
        domain.Added(..) -> True
        _ -> False
      }
    })
  delta
}

fn first_removed(answer: domain.Answer) -> domain.Delta {
  let assert Ok(delta) =
    list.find(answer.deltas, fn(delta) {
      case delta {
        domain.Removed(..) -> True
        _ -> False
      }
    })
  delta
}

fn replace_delta(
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
    draft: answer.draft,
  )
}

fn changed_after(answer: domain.Answer, pointer: String) -> domain.Answer {
  let target = first_changed(answer)
  let assert domain.Changed(
    store:,
    field:,
    before:,
    after:,
    difference:,
    percent:,
  ) = target
  replace_delta(
    answer,
    target,
    domain.Changed(
      store:,
      field:,
      before:,
      after: domain.Citation(..after, pointer:),
      difference:,
      percent:,
    ),
  )
}

fn added_after(answer: domain.Answer, pointer: String) -> domain.Answer {
  let target = first_added(answer)
  let assert domain.Added(store:, field:, after:) = target
  replace_delta(
    answer,
    target,
    domain.Added(store:, field:, after: domain.Citation(..after, pointer:)),
  )
}

fn removed_before(answer: domain.Answer, pointer: String) -> domain.Answer {
  let target = first_removed(answer)
  let assert domain.Removed(store:, field:, before:) = target
  replace_delta(
    answer,
    target,
    domain.Removed(store:, field:, before: domain.Citation(..before, pointer:)),
  )
}

fn empty_store(answer: domain.Answer) -> domain.Answer {
  let target = first_changed(answer)
  let assert domain.Changed(field:, before:, after:, difference:, percent:, ..) =
    target
  replace_delta(
    answer,
    target,
    domain.Changed(store: "", field:, before:, after:, difference:, percent:),
  )
}

fn empty_field(answer: domain.Answer) -> domain.Answer {
  let target = first_changed(answer)
  let assert domain.Changed(store:, before:, after:, difference:, percent:, ..) =
    target
  replace_delta(
    answer,
    target,
    domain.Changed(
      store:,
      field: "",
      before: domain.Citation(..before, pointer: "/rows/0/"),
      after: domain.Citation(..after, pointer: "/rows/0/"),
      difference:,
      percent:,
    ),
  )
}

fn round_two(value: Float) -> Float {
  int.to_float(float.round(value *. 100.0)) /. 100.0
}

fn round_percents(answer: domain.Answer) -> domain.Answer {
  let aggregate = answer.total_sessions_delta
  domain.Answer(
    deltas: list.map(answer.deltas, fn(delta) {
      case delta {
        domain.Changed(store:, field:, before:, after:, difference:, percent:) ->
          domain.Changed(
            store:,
            field:,
            before:,
            after:,
            difference:,
            percent: round_two(percent),
          )
        other -> other
      }
    }),
    total_sessions_delta: domain.Aggregate(
      value_a: aggregate.value_a,
      value_b: aggregate.value_b,
      difference: aggregate.difference,
      percent: round_two(aggregate.percent),
    ),
    draft: answer.draft,
  )
}

fn delta_percent(delta: domain.Delta) -> Float {
  let assert domain.Changed(percent:, ..) = delta
  percent
}

fn bump_percent(answer: domain.Answer) -> domain.Answer {
  let target = script.sessions_delta(answer)
  let assert domain.Changed(
    store:,
    field:,
    before:,
    after:,
    difference:,
    percent:,
  ) = target
  script.with_delta(
    answer,
    domain.Changed(
      store:,
      field:,
      before:,
      after:,
      difference:,
      percent: percent +. 0.02,
    ),
    target,
  )
}

fn sessions_sum_percent() -> Float {
  120.0 /. 1300.0 *. 100.0
}

fn sum_removed() -> domain.Delta {
  domain.Removed(
    store: "maple",
    field: "sessions",
    before: domain.Citation(
      report: support.report_a_name,
      pointer: "/rows/0/sessions",
      value: 300,
    ),
  )
}

fn sum_added() -> domain.Delta {
  domain.Added(
    store: "larch",
    field: "sessions",
    after: domain.Citation(
      report: support.report_b_name,
      pointer: "/rows/0/sessions",
      value: 420,
    ),
  )
}

fn sum_answer(deltas: List(domain.Delta)) -> domain.Answer {
  domain.Answer(
    deltas:,
    total_sessions_delta: domain.Aggregate(
      value_a: 1300,
      value_b: 1420,
      difference: 120,
      percent: sessions_sum_percent(),
    ),
    draft: draft,
  )
}

pub fn too_long_text_test() {
  let huge = string.repeat("9", 1_300_000)
  let text =
    "{\"deltas\":[{\"kind\":\"added\",\"store\":\"a\","
    <> "\"field\":\"b\",\"path_b\":\"/rows/0/b\",\"value_b\":"
    <> huge
    <> "}],\"aggregates\":[],\"draft\":\"\"}"
  let #(result, events) = script.run(script.both_reads(text))
  assert script.refusal(result) == domain.OutputTooLong
  assert domain.refusal_code(domain.OutputTooLong) == "output_too_long"
  assert script.finished(events) == [ports.Failed(domain.OutputTooLong)]
}

pub fn too_long_arguments_test() {
  let huge = "{\"report\":\"" <> string.repeat("9", 1_300_000) <> "\"}"
  let call = ports.ToolCall(id: "c1", name: domain.read_tool, arguments: huge)
  let #(result, events) = script.run([Ok(support.reply("Read.", [call]))])
  assert script.refusal(result) == domain.InvalidToolArguments
  assert script.finished(events) == [ports.Failed(domain.InvalidToolArguments)]
}

pub fn negative_zero_percent_test() {
  let accepted =
    domain.Answer(
      deltas: [],
      total_sessions_delta: domain.Aggregate(
        value_a: 0,
        value_b: 0,
        difference: 0,
        percent: -0.0,
      ),
      draft: draft,
    )
  assert domain.check(accepted) == Ok(Nil)
  let refused =
    domain.Answer(
      deltas: [],
      total_sessions_delta: domain.Aggregate(
        value_a: 0,
        value_b: 0,
        difference: 0,
        percent: 1.0,
      ),
      draft: draft,
    )
  assert domain.check(refused) == Error(domain.WrongArithmetic)
}

pub fn rounded_percents_test() {
  let expected = support.expected_answer(draft)
  let rounded = round_percents(expected)
  let original = delta_percent(script.sessions_delta(expected))
  let changed = delta_percent(script.sessions_delta(rounded))
  assert changed != original
  let #(result, events) =
    script.run(script.both_reads(support.answer_text(rounded)))
  assert script.answer_or(result) == rounded
  assert script.finished(events) == [ports.Answered(rounded)]
}

pub fn percent_off_by_cent_test() {
  let rounded = round_percents(support.expected_answer(draft))
  let bumped = bump_percent(rounded)
  let #(result, events) =
    script.run(script.both_reads(support.answer_text(bumped)))
  assert script.refusal(result) == domain.WrongArithmetic
  assert script.finished(events) == [ports.Failed(domain.WrongArithmetic)]
}

pub fn sessions_sum_test() {
  assert domain.check(sum_answer([sum_removed(), sum_added()])) == Ok(Nil)
  assert domain.check(sum_answer([sum_removed()]))
    == Error(domain.WrongArithmetic)
  assert domain.check(sum_answer([sum_added()]))
    == Error(domain.WrongArithmetic)
}

pub fn bad_pointer_after_changed_test() {
  let answer = changed_after(support.expected_answer(draft), "/rows/3/sessions")
  assert domain.check(answer) == Error(domain.InvalidOutput)
}

pub fn bad_pointer_added_test() {
  let answer =
    added_after(support.expected_answer(draft), "/rows/01/promo_redemptions")
  assert domain.check(answer) == Error(domain.InvalidOutput)
}

pub fn bad_pointer_removed_test() {
  let answer =
    removed_before(support.expected_answer(draft), "/rows/04/promo_redemptions")
  assert domain.check(answer) == Error(domain.InvalidOutput)
}

pub fn row_ten_pointer_test() {
  let answer =
    changed_after(support.expected_answer(draft), "/rows/10/revenue_rub")
  assert domain.check(answer) == Ok(Nil)
}

pub fn empty_store_test() {
  assert domain.check(empty_store(support.expected_answer(draft)))
    == Error(domain.InvalidOutput)
}

pub fn empty_field_test() {
  assert domain.check(empty_field(support.expected_answer(draft)))
    == Error(domain.InvalidOutput)
}

pub fn wrong_aggregate_unit_test() {
  let expected = support.expected_answer(draft)
  let aggregate = expected.total_sessions_delta
  let wrong =
    json.object([
      #("name", json.string("total_sessions_delta")),
      #("unit", json.string("rubles")),
      #("value_a", json.int(aggregate.value_a)),
      #("value_b", json.int(aggregate.value_b)),
      #("value", json.int(aggregate.difference)),
      #("delta_pct", json.float(aggregate.percent)),
    ])
  let text =
    support.document(
      support.deltas_part(expected),
      json.array(from: [wrong], of: fn(value) { value }),
      draft,
    )
  assert output.parse(text, support.task()) == Error(domain.InvalidOutput)
}

pub fn integer_percent_above_limit_test() {
  let expected = support.expected_answer(draft)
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
      #("delta_pct", json.int(domain.int_limit + 1)),
    ])
  let text =
    support.document(
      json.array(from: [delta], of: fn(value) { value }),
      support.aggregates_part(expected),
      draft,
    )
  assert output.parse(text, support.task()) == Error(domain.InvalidOutput)
}
