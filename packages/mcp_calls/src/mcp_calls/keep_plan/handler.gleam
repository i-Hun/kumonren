//// Slice: the lines of a plan, which go one at a time. A line may go when the one
//// before it is done, and it is done when its answer is what the line expects.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_calls/plan.{type Line}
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
  /// It may go with these arguments, every value in its place. A line that waits
  /// has a `look`: how often it went before.
  Go(arguments: String, look: Option(Int))
  /// It waits, and its next look comes later.
  Later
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
      use <- bool.guard(step.waits, Ok(Later))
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
            Ok(arguments) -> {
              let look = option.map(line.wait, fn(_) { step.looks })
              Ok(Go(arguments:, look:))
            }
            Error(Nil) -> stopped("a value does not fit into the arguments")
          }
      }
    }
    Some(_), _ -> stopped("the file has changed since the plan was made")
  }
}

/// What became of a line whose call was made.
pub type End {
  Done
  /// The line has to look again, later.
  Again
  /// The answer is not what the line expects, so no later line may go.
  Failed(why: String)
}

/// Ends a line with the answer of its tool, or one `look` of a line that waits.
/// Only for such a line there may be no answer.
pub fn finish(
  steps: Steps,
  place: Place,
  text: String,
  look: Option(Int),
  answer: Result(String, Nil),
) -> Result(End, StoreError) {
  let Place(turn_id:, list_id:, number:) = place
  let find = fn() {
    use step <- result.try(steps.find(turn_id, list_id, number))
    option.to_result(step, ports.StoreDefect("a finished line without a plan"))
  }
  use step <- result.try(find())
  use line <- result.try(
    plan.read_line(text)
    |> result.replace_error(ports.StoreDefect("a finished line without a call")),
  )
  case plan.still(line, answer), line.wait, answer {
    Some(why), Some(wait), _ -> {
      let minutes = wait.minutes
      let look = option.unwrap(look, 0)
      use _ <- result.try(steps.look_again(
        turn_id,
        list_id,
        number,
        look,
        minutes,
      ))
      use step <- result.map(find())
      case step.waits {
        True -> Again
        False ->
          Failed(why <> " after " <> int.to_string(minutes) <> " minutes")
      }
    }
    _, _, Ok(answer) ->
      case plan.failed(answer, line.expects) {
        Error(why) -> Ok(Failed(why))
        Ok(Nil) ->
          plan.found(answer, step.wanted)
          |> steps.finish(turn_id, list_id, number, _)
          |> result.replace(Done)
      }
    _, _, Error(Nil) -> Error(ports.StoreDefect("a line without an answer"))
  }
}

fn digest(text: String) -> String {
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}
