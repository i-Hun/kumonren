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
import mcp_calls/plan.{type Answer, type Line}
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
    ports.NewStep(number:, digest: digest(line.text), wanted:, tool: line.tool)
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
            Error(_) -> stopped("a value does not fit into the arguments")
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

/// Ends a line with the answer of its tool, or with the reason why there is none.
/// With a `look` a line that waits may still go on waiting.
pub fn finish(
  steps: Steps,
  place: Place,
  text: String,
  look: Option(Int),
  answer: Answer,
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
  let failed = fn(why) {
    let why = string.replace(why, "\n", " ") |> string.slice(0, longest_reason)
    steps.stop(turn_id, list_id, number, why) |> result.replace(Failed(why))
  }
  let wait =
    option.then(look, fn(look) {
      option.map(line.wait, fn(wait) { #(wait, look) })
    })
  case plan.still(option.map(wait, fn(wait) { wait.0 }), answer), wait {
    Some(why), Some(#(wait, look)) -> {
      let minutes = wait.minutes
      use _ <- result.try(steps.look_again(
        turn_id,
        list_id,
        number,
        look,
        minutes,
      ))
      use step <- result.try(find())
      case step.waits {
        True -> Ok(Again)
        False ->
          failed(why <> " after " <> int.to_string(minutes) <> " minutes")
      }
    }
    None, _ | Some(_), None ->
      case answer {
        plan.NoAnswer(why:) -> failed(why)
        plan.Answered(text:) ->
          case plan.meets(text, line.expects) {
            Error(unmet) -> failed(plan.unmet_to_string(unmet))
            Ok(Nil) ->
              plan.found(text, step.wanted)
              |> steps.finish(turn_id, list_id, number, _)
              |> result.replace(Done)
          }
      }
  }
}

/// Characters of a reason that a person reads.
const longest_reason = 300

/// What became of each plan of a turn, as a sentence beside the id of its list. The
/// records say it, not the model.
pub fn ends(
  steps: Steps,
  turn_id: String,
) -> Result(List(#(String, String)), StoreError) {
  use ends <- result.map(steps.ends(turn_id))
  use end <- list.map(ends)
  let ports.PlanEnd(list_id:, calls:, done:, tool:, stopped:) = end
  let of = fn(number) {
    int.to_string(number) <> " of " <> int.to_string(calls)
  }
  let sentence = case done == calls, stopped {
    True, _ -> "The plan was carried out: " <> of(calls) <> " calls."
    False, "" -> "The plan ended after " <> of(done) <> " calls."
    False, _ ->
      "The plan ended at call "
      <> of(done + 1)
      <> ", "
      <> tool
      <> ": "
      <> stopped
      <> ". No later call was made."
  }
  #(list_id, sentence)
}

fn digest(text: String) -> String {
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}
