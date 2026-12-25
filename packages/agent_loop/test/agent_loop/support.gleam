//// Synthetic reports and a scripted model for the tests. No network, no
//// database, no real report content.

import agent_loop/domain
import agent_loop/ports
import gleam/int
import gleam/json
import gleam/list
import gleam/result

pub const report_a_name = "report-a"

pub const report_b_name = "report-b"

pub type Row {
  Row(store: String, fields: List(#(String, Int)))
}

pub fn report_a() -> List(Row) {
  [
    Row(store: "aurora", fields: [
      #("sessions", 7421),
      #("revenue_rub", 9053),
      #("promo_redemptions", 63),
    ]),
    Row(store: "boreal", fields: [
      #("sessions", 6118),
      #("revenue_rub", 4807),
      #("promo_redemptions", 29),
    ]),
    Row(store: "cobalt", fields: [#("sessions", 5342), #("revenue_rub", 8771)]),
    Row(store: "dune", fields: [#("sessions", 4295), #("revenue_rub", 3164)]),
    Row(store: "ember", fields: [
      #("sessions", 8579),
      #("revenue_rub", 2048),
      #("promo_redemptions", 27),
    ]),
  ]
}

pub fn report_b() -> List(Row) {
  [
    Row(store: "ember", fields: [#("sessions", 8579), #("revenue_rub", 2048)]),
    Row(store: "cobalt", fields: [
      #("sessions", 5342),
      #("revenue_rub", 8771),
      #("promo_redemptions", 41),
    ]),
    Row(store: "dune", fields: [#("sessions", 4295), #("revenue_rub", 3164)]),
    Row(store: "aurora", fields: [
      #("sessions", 7421),
      #("revenue_rub", 9849),
      #("promo_redemptions", 63),
    ]),
    Row(store: "boreal", fields: [
      #("sessions", 6633),
      #("revenue_rub", 4807),
      #("promo_redemptions", 29),
    ]),
  ]
}

pub fn read_call(id: String, report: String) -> ports.ToolCall {
  ports.ToolCall(
    id:,
    name: domain.read_tool,
    arguments: json.to_string(json.object([#("report", json.string(report))])),
  )
}

pub fn stores() -> List(String) {
  list.append(
    list.map(report_a(), fn(row) { row.store }),
    list.map(report_b(), row_store),
  )
}

fn row_store(row: Row) -> String {
  row.store
}

pub fn values() -> List(Int) {
  list.append(report_a(), report_b())
  |> list.flat_map(fn(row) { list.map(row.fields, fn(field) { field.1 }) })
}

pub fn task() -> domain.Task {
  domain.Task(report_a: report_a_name, report_b: report_b_name)
}

pub fn report_text(rows: List(Row)) -> String {
  json.to_string(
    json.object([
      #(
        "rows",
        json.array(from: rows, of: fn(row) {
          row
          |> row_entries
          |> json.object
        }),
      ),
    ]),
  )
}

fn row_entries(row: Row) -> List(#(String, json.Json)) {
  row.fields
  |> list.map(fn(field) { #(field.0, json.int(field.1)) })
  |> list.prepend(#("store", json.string(row.store)))
}

pub fn expected_answer(draft: String) -> domain.Answer {
  domain.Answer(
    deltas: expected_deltas(report_a(), report_b()),
    total_sessions_delta: expected_aggregate(report_a(), report_b()),
    draft: draft,
  )
}

fn expected_deltas(a: List(Row), b: List(Row)) -> List(domain.Delta) {
  let changed =
    a
    |> list.index_map(fn(row, index) { #(index, row) })
    |> list.flat_map(fn(entry) { deltas_from_a(entry.0, entry.1, b) })
  let added =
    b
    |> list.index_map(fn(row, index) { #(index, row) })
    |> list.flat_map(fn(entry) { deltas_from_b(entry.0, entry.1, a) })
  list.append(changed, added)
}

fn deltas_from_a(a_index: Int, row: Row, b: List(Row)) -> List(domain.Delta) {
  case row_position(b, row.store) {
    Error(_) -> []
    Ok(#(b_index, other)) ->
      list.filter_map(row.fields, fn(field) {
        let name = field.0
        let value = field.1
        case field_value(other, name) {
          Error(_) ->
            Ok(domain.Removed(
              store: row.store,
              field: name,
              before: domain.Citation(
                report: report_a_name,
                pointer: pointer(a_index, name),
                value: value,
              ),
            ))
          Ok(other_value) ->
            case other_value == value {
              True -> Error(Nil)
              False ->
                Ok(domain.Changed(
                  store: row.store,
                  field: name,
                  before: domain.Citation(
                    report: report_a_name,
                    pointer: pointer(a_index, name),
                    value: value,
                  ),
                  after: domain.Citation(
                    report: report_b_name,
                    pointer: pointer(b_index, name),
                    value: other_value,
                  ),
                  difference: other_value - value,
                  percent: percent(other_value - value, value),
                ))
            }
        }
      })
  }
}

fn deltas_from_b(b_index: Int, row: Row, a: List(Row)) -> List(domain.Delta) {
  case row_position(a, row.store) {
    Error(_) -> []
    Ok(#(_, other)) ->
      list.filter_map(row.fields, fn(field) {
        case field_value(other, field.0) {
          Ok(_) -> Error(Nil)
          Error(_) ->
            Ok(domain.Added(
              store: row.store,
              field: field.0,
              after: domain.Citation(
                report: report_b_name,
                pointer: pointer(b_index, field.0),
                value: field.1,
              ),
            ))
        }
      })
  }
}

type NotFound {
  NoRow(store: String)
  NoField(name: String)
}

fn row_position(
  rows: List(Row),
  store: String,
) -> Result(#(Int, Row), NotFound) {
  rows
  |> list.index_map(fn(row, index) { #(index, row) })
  |> list.find(fn(entry) { entry.1.store == store })
  |> result.replace_error(NoRow(store:))
}

fn field_value(row: Row, name: String) -> Result(Int, NotFound) {
  row.fields
  |> list.find(fn(field) { field.0 == name })
  |> result.map(fn(field) { field.1 })
  |> result.replace_error(NoField(name:))
}

fn pointer(index: Int, field: String) -> String {
  "/rows/" <> int.to_string(index) <> "/" <> field
}

fn percent(difference: Int, base: Int) -> Float {
  case base {
    0 -> 0.0
    _ -> int.to_float(difference) /. int.to_float(base) *. 100.0
  }
}

fn expected_aggregate(a: List(Row), b: List(Row)) -> domain.Aggregate {
  let value_a = sessions_total(a)
  let value_b = sessions_total(b)
  domain.Aggregate(
    value_a:,
    value_b:,
    difference: value_b - value_a,
    percent: percent(value_b - value_a, value_a),
  )
}

fn sessions_total(rows: List(Row)) -> Int {
  list.fold(rows, 0, fn(total, row) {
    case field_value(row, "sessions") {
      Ok(value) -> total + value
      Error(_) -> total
    }
  })
}

pub fn answer_text(answer: domain.Answer) -> String {
  document(deltas_part(answer), aggregates_part(answer), answer.draft)
}

pub fn document(
  deltas: json.Json,
  aggregates: json.Json,
  draft: String,
) -> String {
  json.to_string(
    json.object([
      #("deltas", deltas),
      #("aggregates", aggregates),
      #("draft", json.string(draft)),
    ]),
  )
}

pub fn deltas_part(answer: domain.Answer) -> json.Json {
  json.array(from: answer.deltas, of: delta_text)
}

pub fn aggregates_part(answer: domain.Answer) -> json.Json {
  json.array(from: [answer.total_sessions_delta], of: aggregate_text)
}

pub fn aggregate_part(aggregate: domain.Aggregate) -> json.Json {
  aggregate_text(aggregate)
}

fn delta_text(delta: domain.Delta) -> json.Json {
  case delta {
    domain.Changed(store:, field:, before:, after:, difference:, percent:) ->
      json.object([
        #("kind", json.string("changed")),
        #("store", json.string(store)),
        #("field", json.string(field)),
        #("path_a", json.string(before.pointer)),
        #("path_b", json.string(after.pointer)),
        #("value_a", json.int(before.value)),
        #("value_b", json.int(after.value)),
        #("delta", json.int(difference)),
        #("delta_pct", json.float(percent)),
      ])
    domain.Added(store:, field:, after:) ->
      json.object([
        #("kind", json.string("added")),
        #("store", json.string(store)),
        #("field", json.string(field)),
        #("path_b", json.string(after.pointer)),
        #("value_b", json.int(after.value)),
      ])
    domain.Removed(store:, field:, before:) ->
      json.object([
        #("kind", json.string("removed")),
        #("store", json.string(store)),
        #("field", json.string(field)),
        #("path_a", json.string(before.pointer)),
        #("value_a", json.int(before.value)),
      ])
  }
}

fn aggregate_text(aggregate: domain.Aggregate) -> json.Json {
  json.object([
    #("name", json.string("total_sessions_delta")),
    #("unit", json.string("sessions")),
    #("value_a", json.int(aggregate.value_a)),
    #("value_b", json.int(aggregate.value_b)),
    #("value", json.int(aggregate.difference)),
    #("delta_pct", json.float(aggregate.percent)),
  ])
}
