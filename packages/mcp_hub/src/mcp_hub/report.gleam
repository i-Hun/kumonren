//// Parse and project a report document. Pure: no database, clock or network.
////
//// Only the white-listed fields leave this module, so a forbidden field of the
//// source can never reach an answer.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// The largest number of a report, positive or negative.
pub const value_limit = 1_000_000_000_000_000

/// Bytes. A larger body is refused before parsing, because the VM crashes on a
/// number of a million digits.
pub const body_limit = 262_144

/// A report whose only fields are the white-listed ones. Only `parse` builds one.
pub opaque type Report {
  Report(report_id: String, period: Period, unit: String, rows: List(Row))
}

/// The first and the last day, as the report writes them.
pub type Period {
  Period(from: String, to: String)
}

/// The numbers of one store. `None` is a field that the report does not have.
pub type Row {
  Row(
    store: String,
    sessions: Option(Int),
    revenue_rub: Option(Int),
    promo_redemptions: Option(Int),
    returns: Option(Int),
  )
}

/// Why a body is no report.
pub type ParseError {
  BodyTooLong
  NotAReport(error: json.DecodeError)
}

/// Everything outside the white list is dropped here. A white-listed field with
/// a wrong type refuses the whole document instead of copying or skipping it.
pub fn parse(body: String) -> Result(Report, ParseError) {
  use <- bool.guard(
    string.code_unit_size(body) > body_limit,
    Error(BodyTooLong),
  )
  json.parse(from: body, using: report_decoder())
  |> result.map_error(NotAReport)
}

/// The white list only. An absent optional field stays absent.
pub fn to_json(report: Report) -> String {
  json.to_string(
    json.object([
      #("report_id", json.string(report.report_id)),
      #("period", period_json(report.period)),
      #("unit", json.string(report.unit)),
      #("rows", json.array(report.rows, row_json)),
    ]),
  )
}

/// Pointer to value for every integer present. This dictionary is the set of
/// allowed citations: a forbidden field, a string or a missing row is absent.
pub fn values(report: Report) -> Dict(String, Int) {
  report.rows
  |> list.index_map(fn(row, index) { row_values(row, index) })
  |> list.flatten
  |> dict.from_list
}

fn report_decoder() -> decode.Decoder(Report) {
  use report_id <- decode.field("report_id", decode.string)
  use period <- decode.field("period", period_decoder())
  use unit <- decode.field("unit", decode.string)
  use rows <- decode.field("rows", decode.list(row_decoder()))
  decode.success(Report(report_id:, period:, unit:, rows:))
}

fn period_decoder() -> decode.Decoder(Period) {
  use from <- decode.field("from", decode.string)
  use to <- decode.field("to", decode.string)
  decode.success(Period(from:, to:))
}

fn row_decoder() -> decode.Decoder(Row) {
  use store <- decode.field("store", decode.string)
  // A present field that holds null, a string, an object or a float fails the
  // inner decoder, so it is refused and never treated as absent.
  use sessions <- decode.optional_field(
    "sessions",
    None,
    decode.map(bounded_int(), Some),
  )
  use revenue_rub <- decode.optional_field(
    "revenue_rub",
    None,
    decode.map(bounded_int(), Some),
  )
  use promo_redemptions <- decode.optional_field(
    "promo_redemptions",
    None,
    decode.map(bounded_int(), Some),
  )
  use returns <- decode.optional_field(
    "returns",
    None,
    decode.map(bounded_int(), Some),
  )
  decode.success(Row(
    store:,
    sessions:,
    revenue_rub:,
    promo_redemptions:,
    returns:,
  ))
}

fn bounded_int() -> decode.Decoder(Int) {
  decode.then(decode.int, fn(value) {
    case int.absolute_value(value) <= value_limit {
      True -> decode.success(value)
      False -> decode.failure(value, "an integer within the limit")
    }
  })
}

fn period_json(period: Period) -> json.Json {
  json.object([
    #("from", json.string(period.from)),
    #("to", json.string(period.to)),
  ])
}

fn row_json(row: Row) -> json.Json {
  json.object(
    list.flatten([
      [#("store", json.string(row.store))],
      optional_json("sessions", row.sessions),
      optional_json("revenue_rub", row.revenue_rub),
      optional_json("promo_redemptions", row.promo_redemptions),
      optional_json("returns", row.returns),
    ]),
  )
}

fn optional_json(
  name: String,
  value: Option(Int),
) -> List(#(String, json.Json)) {
  case value {
    Some(value) -> [#(name, json.int(value))]
    None -> []
  }
}

fn row_values(row: Row, index: Int) -> List(#(String, Int)) {
  let prefix = "/rows/" <> int.to_string(index) <> "/"
  list.flatten([
    optional_value(prefix <> "sessions", row.sessions),
    optional_value(prefix <> "revenue_rub", row.revenue_rub),
    optional_value(prefix <> "promo_redemptions", row.promo_redemptions),
    optional_value(prefix <> "returns", row.returns),
  ])
}

fn optional_value(name: String, value: Option(Int)) -> List(#(String, Int)) {
  case value {
    Some(value) -> [#(name, value)]
    None -> []
  }
}
