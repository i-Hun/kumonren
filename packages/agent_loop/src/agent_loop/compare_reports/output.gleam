//// Parse the final text of the model into an answer. The JSON object lies
//// between the first "{" and last "}". A code fence and prose around it are
//// allowed, as long as the prose has no braces.

import agent_loop/domain
import gleam/bit_array
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string

/// Checks the shape against the task, not the arithmetic.
pub fn parse(
  text: String,
  task: domain.Task,
) -> Result(domain.Answer, domain.Refusal) {
  case
    bit_array.byte_size(bit_array.from_string(text)) > domain.answer_byte_limit
  {
    True -> Error(domain.OutputTooLong)
    False -> {
      use payload <- result.try(object_text(text))
      case json.parse(from: payload, using: answer_decoder(task)) {
        Ok(answer) -> Ok(answer)
        Error(json.UnexpectedEndOfInput) -> Error(domain.OutputNotJson)
        Error(json.UnexpectedByte(_)) -> Error(domain.OutputNotJson)
        Error(json.UnexpectedSequence(_)) -> Error(domain.OutputNotJson)
        Error(json.UnableToDecode(_)) -> Error(domain.InvalidOutput)
      }
    }
  }
}

fn object_text(text: String) -> Result(String, domain.Refusal) {
  let graphemes = string.to_graphemes(text)
  let indexed =
    list.index_map(graphemes, fn(grapheme, index) { #(index, grapheme) })
  let first = list.find(indexed, fn(pair) { pair.1 == "{" })
  let last = list.find(list.reverse(indexed), fn(pair) { pair.1 == "}" })
  case first, last {
    Ok(#(start, _)), Ok(#(stop, _)) if start <= stop -> {
      let length = stop - start + 1
      let object = graphemes |> list.drop(start) |> list.take(length)
      Ok(string.concat(object))
    }
    _, _ -> Error(domain.OutputNotJson)
  }
}

type Number {
  FloatNumber(Float)
  IntNumber(Int)
}

type RawAggregate {
  RawAggregate(
    name: String,
    unit: String,
    value_a: Int,
    value_b: Int,
    difference: Int,
    percent: Float,
  )
}

fn answer_decoder(task: domain.Task) -> decode.Decoder(domain.Answer) {
  use deltas <- decode.field("deltas", decode.list(delta_decoder(task)))
  use aggregates <- decode.field("aggregates", decode.list(aggregate_decoder()))
  use draft <- decode.field("draft", decode.string)
  case aggregates {
    [
      RawAggregate(
        name: "total_sessions_delta",
        unit: "sessions",
        value_a:,
        value_b:,
        difference:,
        percent:,
      ),
    ] -> {
      let aggregate =
        domain.Aggregate(value_a:, value_b:, difference:, percent:)
      decode.success(domain.Answer(
        deltas:,
        total_sessions_delta: aggregate,
        draft:,
      ))
    }
    _ -> decode.failure(empty_answer(), expected: "one sessions aggregate")
  }
}

fn empty_answer() -> domain.Answer {
  domain.Answer(
    deltas: [],
    total_sessions_delta: domain.Aggregate(
      value_a: 0,
      value_b: 0,
      difference: 0,
      percent: 0.0,
    ),
    draft: "",
  )
}

fn delta_decoder(task: domain.Task) -> decode.Decoder(domain.Delta) {
  use kind <- decode.then(kind_decoder())
  case kind {
    "changed" -> changed_decoder(task)
    "added" -> added_decoder(task)
    "removed" -> removed_decoder(task)
    _ -> decode.failure(placeholder_delta(), expected: "a known delta kind")
  }
}

fn kind_decoder() -> decode.Decoder(String) {
  use kind <- decode.field("kind", decode.string)
  decode.success(kind)
}

fn placeholder_delta() -> domain.Delta {
  domain.Removed(
    store: "",
    field: "",
    before: domain.Citation(report: "", pointer: "", value: 0),
  )
}

fn changed_decoder(task: domain.Task) -> decode.Decoder(domain.Delta) {
  use store <- decode.field("store", decode.string)
  use field <- decode.field("field", decode.string)
  use path_a <- decode.field("path_a", decode.string)
  use path_b <- decode.field("path_b", decode.string)
  use value_a <- decode.field("value_a", bounded_int_decoder())
  use value_b <- decode.field("value_b", bounded_int_decoder())
  use difference <- decode.field("delta", bounded_int_decoder())
  use percent <- decode.field("delta_pct", percent_decoder())
  decode.success(domain.Changed(
    store:,
    field:,
    before: domain.Citation(
      report: task.report_a,
      pointer: path_a,
      value: value_a,
    ),
    after: domain.Citation(
      report: task.report_b,
      pointer: path_b,
      value: value_b,
    ),
    difference:,
    percent:,
  ))
}

fn added_decoder(task: domain.Task) -> decode.Decoder(domain.Delta) {
  use store <- decode.field("store", decode.string)
  use field <- decode.field("field", decode.string)
  use path_b <- decode.field("path_b", decode.string)
  use value_b <- decode.field("value_b", bounded_int_decoder())
  decode.success(domain.Added(
    store:,
    field:,
    after: domain.Citation(
      report: task.report_b,
      pointer: path_b,
      value: value_b,
    ),
  ))
}

fn removed_decoder(task: domain.Task) -> decode.Decoder(domain.Delta) {
  use store <- decode.field("store", decode.string)
  use field <- decode.field("field", decode.string)
  use path_a <- decode.field("path_a", decode.string)
  use value_a <- decode.field("value_a", bounded_int_decoder())
  decode.success(domain.Removed(
    store:,
    field:,
    before: domain.Citation(
      report: task.report_a,
      pointer: path_a,
      value: value_a,
    ),
  ))
}

fn aggregate_decoder() -> decode.Decoder(RawAggregate) {
  use name <- decode.field("name", decode.string)
  use unit <- decode.field("unit", decode.string)
  use value_a <- decode.field("value_a", bounded_int_decoder())
  use value_b <- decode.field("value_b", bounded_int_decoder())
  use difference <- decode.field("value", bounded_int_decoder())
  use percent <- decode.field("delta_pct", percent_decoder())
  decode.success(RawAggregate(
    name:,
    unit:,
    value_a:,
    value_b:,
    difference:,
    percent:,
  ))
}

fn bounded_int_decoder() -> decode.Decoder(Int) {
  decode.new_primitive_decoder("Int", fn(data) {
    case decode.run(data, decode.int) {
      Ok(value) ->
        case domain.within_limit(value) {
          True -> Ok(value)
          False -> Error(0)
        }
      Error(_) -> Error(0)
    }
  })
}

fn percent_decoder() -> decode.Decoder(Float) {
  decode.new_primitive_decoder("Float", fn(data) {
    case decode.run(data, number_decoder()) {
      Ok(FloatNumber(value)) -> Ok(value)
      Ok(IntNumber(value)) ->
        case domain.within_limit(value) {
          True -> Ok(int.to_float(value))
          False -> Error(0.0)
        }
      Error(_) -> Error(0.0)
    }
  })
}

fn number_decoder() -> decode.Decoder(Number) {
  decode.new_primitive_decoder("Number", fn(data) {
    case decode.run(data, decode.float) {
      Ok(value) -> Ok(FloatNumber(value))
      Error(_) ->
        case decode.run(data, decode.int) {
          Ok(value) -> Ok(IntNumber(value))
          Error(_) -> Error(FloatNumber(0.0))
        }
    }
  })
}
