//// The report decoder drops everything outside the white list and projects the
//// rest. It needs no database.

import gleam/dict
import gleam/list
import gleam/result
import gleam/string
import mcp_hub/report
import mcp_hub/support

fn field(name: String, value: String) -> String {
  "\"" <> name <> "\":" <> value
}

fn row(fields: List(String)) -> String {
  "{" <> string.join(fields, ",") <> "}"
}

fn body(rows: List(String)) -> String {
  "{\"report_id\":\"R-1\","
  <> "\"period\":{\"from\":\"2026-01-01\",\"to\":\"2026-01-02\"},"
  <> "\"unit\":\"store\",\"rows\":["
  <> string.join(rows, ",")
  <> "]}"
}

fn store(value: String) -> String {
  field("store", "\"" <> value <> "\"")
}

fn one_row(fields: List(String)) -> String {
  body([row(fields)])
}

fn refused(body: String) -> Bool {
  result.is_error(report.parse(body))
}

fn parsed(body: String) -> report.Report {
  let assert Ok(parsed) = report.parse(body)
  parsed
}

pub fn leak_scanner_negative_test() -> Nil {
  let tokens = support.forbidden_tokens(support.frozen("atlas-a.json"))
  assert tokens != []
  let planted = "PLANTED-LEAK-TOKEN"
  assert support.scan(
      "before " <> planted <> " after",
      list.append(
        [
          planted,
        ],
        tokens,
      ),
    )
    == [planted]
  // An integer token must stand alone.
  assert support.scan("1200 and 12", ["12"]) == ["12"]
  assert support.scan("120 only", ["12"]) == []

  let assert Ok(parsed_a) = report.parse(support.frozen("atlas-a.json"))
  let assert Ok(parsed_b) = report.parse(support.frozen("atlas-b.json"))
  assert support.scan(report.to_json(parsed_a), tokens) == []
  let tokens_b = support.forbidden_tokens(support.frozen("atlas-b.json"))
  assert tokens_b != []
  assert support.scan(report.to_json(parsed_b), tokens_b) == []
}

pub fn planted_forbidden_fields_are_dropped_test() -> Nil {
  let body =
    "{\"secret_top\":\"TOP-SECRET\","
    <> "\"report_id\":\"R-1\","
    <> "\"period\":{\"from\":\"2026-01-01\",\"to\":\"2026-01-02\","
    <> "\"secret_period\":\"PERIOD-SECRET\"},"
    <> "\"unit\":\"store\","
    <> "\"rows\":[{\"store\":\"S-1\",\"sessions\":7,"
    <> "\"customer_email\":\"ROW-SECRET\","
    <> "\"nested\":{\"deep\":\"NESTED-SECRET\",\"visits\":424242}}],"
    <> "\"meta\":{\"agent\":\"META-SECRET\"}}"
  let content = report.to_json(parsed(body))
  assert support.scan(content, [
      "TOP-SECRET",
      "PERIOD-SECRET",
      "ROW-SECRET",
      "NESTED-SECRET",
      "META-SECRET",
      "424242",
      "secret_top",
      "secret_period",
      "customer_email",
      "nested",
      "visits",
      "meta",
    ])
    == []
  assert report.values(parsed(body))
    == dict.from_list([#("/rows/0/sessions", 7)])
}

pub fn white_listed_fields_with_a_wrong_type_are_refused_test() -> Nil {
  let sessions = fn(value: String) { refused(one_row([store("S-1"), value])) }
  assert sessions(field("sessions", "\"7\""))
  assert sessions(field("sessions", "{\"n\":7}"))
  assert sessions(field("sessions", "null"))
  assert sessions(field("sessions", "7.5"))
  assert sessions(field("sessions", "true"))
  assert sessions(field("sessions", "[]"))
  assert refused(one_row([field("store", "7")]))
  assert refused(one_row([field("store", "null")]))
  assert refused(one_row([field("store", "{\"n\":1}")]))
  assert refused(one_row([field("revenue_rub", "\"1\"")]))
  assert refused(one_row([field("promo_redemptions", "{\"n\":1}")]))
  assert refused(one_row([store("S-1"), field("returns", "\"1\"")]))
  assert refused(one_row([store("S-1"), field("revenue_rub", "null")]))
  assert refused(body([]) |> replace("\"unit\":\"store\"", "\"unit\":null"))
}

fn replace(text: String, from: String, to: String) -> String {
  string.replace(text, from, to)
}

fn period_override(value: String) -> String {
  let period = "\"period\":{\"from\":\"2026-01-01\",\"to\":\"2026-01-02\"}"
  body([]) |> replace(period, "\"period\":" <> value)
}

pub fn the_period_and_the_top_level_are_checked_test() -> Nil {
  assert refused(period_override("\"x\""))
  assert refused(period_override("null"))
  assert refused(period_override("{\"from\":7,\"to\":\"2026-01-02\"}"))
  assert refused(period_override("{\"from\":\"2026-01-01\"}"))
  assert refused(
    one_row([store("S-1")])
    |> replace("\"from\":\"2026-01-01\"", "\"from\":7"),
  )
  assert refused(
    one_row([store("S-1")])
    |> replace("\"to\":\"2026-01-02\"", "\"to\":null"),
  )
  assert refused(
    one_row([store("S-1")])
    |> replace("\"report_id\":\"R-1\"", "\"report_id\":7"),
  )
  assert refused(
    one_row([store("S-1")])
    |> replace("\"report_id\":\"R-1\"", "\"no_id\":\"R-1\""),
  )
  assert refused(one_row(["\"sessions\":1"]))
  assert refused(one_row(["\"no_store\":1"]))
  assert refused("[]")
  assert refused("{\"report_id\":\"R-1\",\"rows\":{},\"unit\":\"store\"}")
}

pub fn integers_stay_within_the_limit_test() -> Nil {
  let limit = "1000000000000000"
  let over = "1000000000000001"
  let assert Ok(parsed) =
    report.parse(one_row([store("S-1"), field("sessions", limit)]))
  assert report.values(parsed)
    == dict.from_list([#("/rows/0/sessions", 1_000_000_000_000_000)])
  let assert Ok(negative) =
    report.parse(one_row([store("S-1"), field("sessions", "-" <> limit)]))
  assert report.values(negative)
    == dict.from_list([#("/rows/0/sessions", -1_000_000_000_000_000)])
  assert refused(one_row([store("S-1"), field("sessions", over)]))
  assert refused(one_row([store("S-1"), field("sessions", "-" <> over)]))
}

pub fn pointers_match_the_source_test() -> Nil {
  assert_pointers("atlas-a.json")
  assert_pointers("atlas-b.json")
}

fn assert_pointers(name: String) -> Nil {
  let source = support.frozen(name)
  let values = report.parse(source) |> result_values
  assert values == dict.from_list(support.source_pointers(source))
  assert dict.size(values) > 0
}

fn result_values(
  result: Result(report.Report, report.ParseError),
) -> dict.Dict(String, Int) {
  let assert Ok(parsed) = result
  report.values(parsed)
}

pub fn absent_optionals_keep_rows_in_place_test() -> Nil {
  let body =
    body([
      row([store("S-01"), field("sessions", "11")]),
      row([store("S-02")]),
      row([
        store("S-03"),
        field("sessions", "22"),
        field("revenue_rub", "33"),
      ]),
    ])
  let parsed = parsed(body)
  let values = report.values(parsed)
  assert values
    == dict.from_list([
      #("/rows/0/sessions", 11),
      #("/rows/2/sessions", 22),
      #("/rows/2/revenue_rub", 33),
    ])
  let content = report.to_json(parsed)
  assert support.row_stores(content) == ["S-01", "S-02", "S-03"]
  assert dict.from_list(support.source_pointers(content)) == values
  assert !string.contains(content, "promo_redemptions")
  assert !string.contains(content, "\"sessions\":null")
}
