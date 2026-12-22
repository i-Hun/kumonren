//// Rules of the agent loop. Pure: no model, network, database or process.

import gleam/float
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// A turn may ask the model at most this many times.
pub const request_limit = 4

/// The only tool the loop knows.
pub const read_tool = "atlas.read"

/// The largest integer an answer may carry.
pub const int_limit = 1_000_000_000_000_000

/// The final text may not be larger. Erlang `json:decode` raises
/// `system_limit` on a JSON integer of about 1.3 million digits.
pub const answer_byte_limit = 200_000

/// Tool arguments may not be larger, for the same reason.
pub const arguments_byte_limit = 10_000

const percent_tolerance = 0.005_000_001

pub type Task {
  Task(report_a: String, report_b: String)
}

pub type Citation {
  Citation(report: String, pointer: String, value: Int)
}

pub type Delta {
  Changed(
    store: String,
    field: String,
    before: Citation,
    after: Citation,
    difference: Int,
    percent: Float,
  )
  Added(store: String, field: String, after: Citation)
  Removed(store: String, field: String, before: Citation)
}

pub type Aggregate {
  Aggregate(value_a: Int, value_b: Int, difference: Int, percent: Float)
}

pub type Answer {
  Answer(deltas: List(Delta), total_sessions_delta: Aggregate, draft: String)
}

/// Why a turn failed. A refusal never carries model text.
pub type Refusal {
  TooManyRequests
  UnknownTool
  InvalidToolArguments
  ExtraToolCall
  RepeatedRead
  UnknownReport
  ReportsNotRead
  OutputNotJson
  OutputTooLong
  InvalidOutput
  WrongArithmetic
  ModelUnavailable
  ModelDenied(code: String)
  ToolUnavailable
  ToolDenied(code: String)
}

pub fn refusal_code(refusal: Refusal) -> String {
  case refusal {
    TooManyRequests -> "too_many_requests"
    UnknownTool -> "unknown_tool"
    InvalidToolArguments -> "invalid_tool_arguments"
    ExtraToolCall -> "extra_tool_call"
    RepeatedRead -> "repeated_read"
    UnknownReport -> "unknown_report"
    ReportsNotRead -> "reports_not_read"
    OutputNotJson -> "output_not_json"
    OutputTooLong -> "output_too_long"
    InvalidOutput -> "invalid_output"
    WrongArithmetic -> "wrong_arithmetic"
    ModelUnavailable -> "model_unavailable"
    // The hub names the reason, such as a limit of the turn.
    ModelDenied(code) -> code
    ToolUnavailable -> "tool_unavailable"
    ToolDenied(_) -> "tool_denied"
  }
}

/// An integer small enough to convert to a float without overflow.
pub fn within_limit(value: Int) -> Bool {
  int.absolute_value(value) <= int_limit
}

/// Check the shape, then the arithmetic. Shape gives `InvalidOutput`,
/// arithmetic gives `WrongArithmetic`.
pub fn check(answer: Answer) -> Result(Nil, Refusal) {
  use _ <- result.try(shape(answer))
  arithmetic(answer)
}

fn shape(answer: Answer) -> Result(Nil, Refusal) {
  use _ <- result.try(list.try_each(answer.deltas, delta_shape))
  use _ <- result.try(int_shape(answer.total_sessions_delta.value_a))
  use _ <- result.try(aggregate_shape(answer.total_sessions_delta))
  case unique_pairs(answer.deltas) {
    True -> Ok(Nil)
    False -> Error(InvalidOutput)
  }
}

fn delta_shape(delta: Delta) -> Result(Nil, Refusal) {
  case delta {
    Changed(store:, field:, before:, after:, difference:, ..) -> {
      use _ <- result.try(non_empty(store, field))
      use _ <- result.try(citation_shape(before, field))
      use _ <- result.try(citation_shape(after, field))
      use _ <- result.try(int_shape(difference))
      case before.value == after.value {
        True -> Error(InvalidOutput)
        False -> Ok(Nil)
      }
    }
    Added(store:, field:, after:) -> {
      use _ <- result.try(non_empty(store, field))
      use _ <- result.try(citation_shape(after, field))
      Ok(Nil)
    }
    Removed(store:, field:, before:) -> {
      use _ <- result.try(non_empty(store, field))
      use _ <- result.try(citation_shape(before, field))
      Ok(Nil)
    }
  }
}

fn non_empty(store: String, field: String) -> Result(Nil, Refusal) {
  case store == "" || field == "" {
    True -> Error(InvalidOutput)
    False -> Ok(Nil)
  }
}

fn citation_shape(citation: Citation, field: String) -> Result(Nil, Refusal) {
  use _ <- result.try(int_shape(citation.value))
  case pointer_matches(citation.pointer, field) {
    True -> Ok(Nil)
    False -> Error(InvalidOutput)
  }
}

fn int_shape(value: Int) -> Result(Nil, Refusal) {
  case within_limit(value) {
    True -> Ok(Nil)
    False -> Error(InvalidOutput)
  }
}

fn aggregate_shape(aggregate: Aggregate) -> Result(Nil, Refusal) {
  use _ <- result.try(int_shape(aggregate.value_a))
  use _ <- result.try(int_shape(aggregate.value_b))
  use _ <- result.try(int_shape(aggregate.difference))
  Ok(Nil)
}

fn pointer_matches(pointer: String, field: String) -> Bool {
  case string.split(pointer, "/") {
    ["", "rows", index, pointer_field] ->
      pointer_field == field && canonical_index(index)
    _ -> False
  }
}

fn canonical_index(index: String) -> Bool {
  let digits = string.to_graphemes(index)
  case digits {
    [] -> False
    ["0"] -> True
    [first, ..] ->
      first != "0" && list.all(digits, string.contains("0123456789", _))
  }
}

fn unique_pairs(deltas: List(Delta)) -> Bool {
  let pairs =
    list.map(deltas, fn(delta) { #(delta_store(delta), delta_field(delta)) })
  list.length(list.unique(pairs)) == list.length(pairs)
}

fn delta_store(delta: Delta) -> String {
  case delta {
    Changed(store:, ..) -> store
    Added(store:, ..) -> store
    Removed(store:, ..) -> store
  }
}

fn delta_field(delta: Delta) -> String {
  case delta {
    Changed(field:, ..) -> field
    Added(field:, ..) -> field
    Removed(field:, ..) -> field
  }
}

fn arithmetic(answer: Answer) -> Result(Nil, Refusal) {
  use _ <- result.try(list.try_each(answer.deltas, delta_arithmetic))
  use _ <- result.try(aggregate_arithmetic(answer.total_sessions_delta))
  case answer.total_sessions_delta.difference == sessions_sum(answer.deltas) {
    True -> Ok(Nil)
    False -> Error(WrongArithmetic)
  }
}

fn delta_arithmetic(delta: Delta) -> Result(Nil, Refusal) {
  case delta {
    Changed(before:, after:, difference:, percent:, ..) ->
      case difference == after.value - before.value {
        True -> percent_matches(percent, difference, before.value)
        False -> Error(WrongArithmetic)
      }
    Added(..) | Removed(..) -> Ok(Nil)
  }
}

fn aggregate_arithmetic(aggregate: Aggregate) -> Result(Nil, Refusal) {
  case aggregate.difference == aggregate.value_b - aggregate.value_a {
    True ->
      percent_matches(
        aggregate.percent,
        aggregate.difference,
        aggregate.value_a,
      )
    False -> Error(WrongArithmetic)
  }
}

fn percent_matches(
  percent: Float,
  difference: Int,
  base: Int,
) -> Result(Nil, Refusal) {
  case base {
    0 ->
      case percent >=. 0.0 && percent <=. 0.0 {
        True -> Ok(Nil)
        False -> Error(WrongArithmetic)
      }
    _ -> {
      let expected = int.to_float(difference) /. int.to_float(base) *. 100.0
      case float.absolute_value(percent -. expected) <=. percent_tolerance {
        True -> Ok(Nil)
        False -> Error(WrongArithmetic)
      }
    }
  }
}

fn sessions_sum(deltas: List(Delta)) -> Int {
  list.fold(deltas, 0, fn(total, delta) {
    case delta {
      Changed(field: "sessions", difference:, ..) -> total + difference
      Added(field: "sessions", after:, ..) -> total + after.value
      Removed(field: "sessions", before:, ..) -> total - before.value
      _ -> total
    }
  })
}
