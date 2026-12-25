//// Slice: the lines of a plan, which go one at a time. A line may go when the one
//// before it is done, and it is done when its answer is what the line expects.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mcp_calls/plan.{type Line, type Unmet}
import mcp_calls/ports.{type Steps, type StoreError}

/// Where a line stands: the turn, the id of its list and its number.
pub type Place {
  Place(turn_id: String, list_id: String, number: Int)
}

pub fn keep(
  steps: Steps,
  turn_id: String,
  list_id: String,
  lines: List(Line),
) -> Result(Nil, StoreError) {
  let takes = list.flat_map(lines, fn(line) { line.takes })
  list.index_map(lines, fn(line, index) {
    let number = index + 1
    let wanted =
      list.filter(takes, fn(take) { take.from == number })
      |> list.map(fn(take) { take.place })
      |> list.unique
    ports.NewStep(number:, digest: digest(line.text), wanted:)
  })
  |> steps.keep(turn_id, list_id, _)
}

pub type Turn {
  /// The line belongs to no plan.
  Free
  /// It may go with these arguments, every value in its place.
  Go(arguments: String)
  /// It may not, and never will in this plan.
  Stopped(why: String)
}

/// What may be done with a line now. The same line gives the same arguments.
pub fn next(
  steps: Steps,
  place: Place,
  text: String,
) -> Result(Turn, StoreError) {
  let Place(turn_id:, list_id:, number:) = place
  use found <- result.try(steps.find(turn_id, list_id, number))
  let stopped = fn(why) { Ok(Stopped(why)) }
  let same = digest(text)
  case found, plan.read_line(text) {
    None, _ -> Ok(Free)
    Some(step), Ok(line) if step.digest == same -> {
      use <- bool.guard(
        !step.may_go,
        stopped("the call before it did not succeed"),
      )
      let sources = list.map(line.takes, fn(take) { take.from }) |> list.unique
      use answers <- result.try(steps.values(turn_id, list_id, sources))
      let values =
        list.try_map(line.takes, fn(take) {
          list.key_find(answers, take.from)
          |> result.try(list.key_find(_, take.place))
          |> result.map(fn(value) { #(take.mark, value) })
          |> result.replace_error(take)
        })
      case values {
        Error(take) ->
          stopped(
            "the answer to "
            <> int.to_string(take.from)
            <> " has no short value for "
            <> take.mark,
          )
        Ok(values) ->
          case plan.fill(line.arguments, values) {
            Ok(arguments) -> Ok(Go(arguments:))
            Error(_) -> stopped("a value does not fit into the arguments")
          }
      }
    }
    Some(_), _ -> stopped("the file has changed since the plan was made")
  }
}

/// Ends a line with the answer of its tool. The error says what the answer does
/// not hold, and then no later line may go.
pub fn finish(
  steps: Steps,
  place: Place,
  text: String,
  answer: String,
) -> Result(Result(Nil, Unmet), StoreError) {
  let Place(turn_id:, list_id:, number:) = place
  use step <- result.try(steps.find(turn_id, list_id, number))
  case step, plan.read_line(text) {
    Some(step), Ok(line) ->
      case plan.meets(answer, line.expects) {
        Error(unmet) -> Ok(Error(unmet))
        Ok(Nil) ->
          plan.found(answer, step.wanted)
          |> steps.finish(turn_id, list_id, number, _)
          |> result.map(Ok)
      }
    _, _ -> Error(ports.StoreDefect("a finished line without a plan"))
  }
}

fn digest(text: String) -> String {
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}
