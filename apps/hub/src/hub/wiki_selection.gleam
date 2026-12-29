//// Sharing is an allowlist, not redaction. A model may omit an assertion
//// but never supply the field, the value or any part of the team's text.

import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/set
import gleam/string
import gleam/time/calendar

/// Match entire statements, not lines or sentences inside them. Number only
/// the distinct safe facts so even gaps in the source are not disclosed.
pub fn candidates(texts: List(String)) -> List(#(String, String)) {
  let facts =
    texts
    |> list.filter_map(fn(text) {
      use #(field, value) <- result.try(string.split_once(text, ": "))
      case allowed(field, value) {
        True -> Ok(#(field, value))
        False -> Error(Nil)
      }
    })
    |> list.unique
  // Different owners may disagree, but a reader must not choose between
  // incompatible values on a single page.
  let by_field = list.group(facts, fn(fact) { fact.0 })
  list.filter(facts, fn(fact) { dict.get(by_field, fact.0) == Ok([fact]) })
}

fn allowed(field: String, value: String) -> Bool {
  case field {
    "Release status" ->
      list.contains(["shipped", "planned", "delayed", "blocked"], value)
    "Version" -> version(value)
    "Deadline" -> deadline(value)
    _ -> False
  }
}

fn version(value: String) -> Bool {
  string.code_unit_size(value) <= 11
  && case string.split(value, ".") {
    [_, _, _] as parts ->
      list.all(parts, fn(part) {
        case int.parse(part) {
          Ok(n) -> n >= 0 && n <= 999 && int.to_string(n) == part
          Error(Nil) -> False
        }
      })
    _ -> False
  }
}

fn deadline(value: String) -> Bool {
  string.code_unit_size(value) == 10
  && case string.split(value, "-") |> list.map(int.parse) {
    [Ok(year), Ok(month), Ok(day)] if year >= 1000 && year <= 9999 ->
      case calendar.month_from_int(month) {
        Ok(month_name) -> {
          let date = calendar.Date(year:, month: month_name, day:)
          calendar.is_valid_date(date)
          && value
          == int.to_string(year) <> "-" <> two(month) <> "-" <> two(day)
        }
        Error(Nil) -> False
      }
    _ -> False
  }
}

fn two(n: Int) -> String {
  string.pad_start(int.to_string(n), to: 2, with: "0")
}

/// Run inside models.map_output, before saving anything. Neither reasoning
/// nor a rejected reply may survive the call.
pub fn select(facts: List(#(String, String)), output: String) -> String {
  let reply = {
    use content <- decode.field("content", decode.string)
    use calls <- decode.field("tool_calls", decode.list(decode.dynamic))
    use cut <- decode.optional_field("cut", False, decode.bool)
    decode.success(#(content, calls, cut))
  }
  case json.parse(output, reply) {
    Ok(#(content, [], False)) ->
      json.array(indices(content, list.length(facts)), json.int)
      |> json.to_string
    Ok(_) | Error(_) -> "[]"
  }
}

// A malformed item invalidates the entire selection, including on replay.
fn indices(text: String, count: Int) -> List(Int) {
  case json.parse(text, decode.list(decode.int)) {
    Ok(items) ->
      case
        list.length(items) <= count
        && list.all(items, fn(i) { i >= 0 && i < count })
        && list.unique(items) == items
      {
        True -> items
        False -> []
      }
    Error(_) -> []
  }
}

/// The paid request digest binds indices to this exact candidate list.
/// Reconstruct in source order; no model-generated text reaches the team.
pub fn replay(
  facts: List(#(String, String)),
  saved: String,
) -> List(#(String, String)) {
  let chosen = set.from_list(indices(saved, list.length(facts)))
  list.index_fold(facts, [], fn(selected, fact, index) {
    case set.contains(chosen, index) {
      True -> [fact, ..selected]
      False -> selected
    }
  })
  |> list.reverse
}
