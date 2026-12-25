//// A list of calls, and what makes a plan of it: a line may take values from the
//// answers of earlier lines and say what its own answer must hold. Pure.

import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import mcp_calls/arguments
import mcp_calls/value.{type Value}

pub type Line {
  Line(
    /// As it stands in the file.
    text: String,
    tool: String,
    arguments: String,
    takes: List(Take),
    expects: List(Expect),
  )
}

/// `mark` in the arguments stands for the value at `place` in the answer to the
/// line `from`.
pub type Take {
  Take(mark: String, from: Int, place: String)
}

pub type Expect {
  Expect(place: String, value: Value)
}

const shape =
  "{\"tool\": string, \"arguments\": object}, with numbers of up to 15 digits and no large exponent, and for a plan \"with\": {\"MARK\": \"LINE/place\"} and \"expect\": {\"/place\": value}"

const fields = ["tool", "arguments", "with", "expect"]

/// Which line of a list is no call.
pub type UnreadableLine {
  UnreadableLine(number: Int, problem: LineProblem)
}

/// Why a text is no line of a list.
pub type LineProblem {
  NotDecoded(error: json.DecodeError)
  FieldNotKnown
  PlaceNotAllowed
  MarkNotAllowed
}

/// For the model that wrote the list.
pub fn unreadable_line_to_string(unreadable: UnreadableLine) -> String {
  "line " <> int.to_string(unreadable.number) <> " must be " <> shape
}

/// Reads a list of calls, one on each line that is not blank.
pub fn read(text: String) -> Result(List(Line), UnreadableLine) {
  string.split(text, "\n")
  |> list.index_map(fn(line, index) { #(index + 1, line) })
  |> list.filter(fn(line) { string.trim(line.1) != "" })
  |> list.try_map(fn(line) {
    read_line(line.1) |> result.map_error(UnreadableLine(line.0, _))
  })
}

/// Reads one line as `read` does.
pub fn read_line(text: String) -> Result(Line, LineProblem) {
  use #(tool, arguments) <- result.try(
    arguments.read_call(text) |> result.map_error(NotDecoded),
  )
  let decoder = {
    // A check with a typing error would be no check.
    use names <- decode.then(decode.dict(decode.string, decode.dynamic))
    use takes <- decode.optional_field("with", [], pairs(take()))
    use expects <- decode.optional_field("expect", [], pairs(value.decoder()))
    let known = list.all(dict.keys(names), list.contains(fields, _))
    decode.success(#(known, takes, expects))
  }
  use #(known, takes, expects) <- result.try(
    json.parse(text, decoder) |> result.map_error(NotDecoded),
  )
  let takes = list.map(takes, fn(take) { Take(take.0, take.1.0, take.1.1) })
  let expects = list.map(expects, fn(expect) { Expect(expect.0, expect.1) })
  let places =
    list.append(
      list.map(takes, fn(take) { take.place }),
      list.map(expects, fn(expect) { expect.place }),
    )
  let marks = list.map(takes, fn(take) { take.mark })
  use <- bool.guard(!known, Error(FieldNotKnown))
  use <- bool.guard(!list.all(places, value.is_place), Error(PlaceNotAllowed))
  use <- bool.guard(!list.all(marks, is_mark), Error(MarkNotAllowed))
  Ok(Line(text:, tool:, arguments:, takes:, expects:))
}

fn pairs(inner: Decoder(a)) -> Decoder(List(#(String, a))) {
  decode.dict(decode.string, inner)
  |> decode.map(fn(fields) {
    dict.to_list(fields) |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  })
}

/// `4/web_url`, or `4` for all of the answer.
fn take() -> Decoder(#(Int, String)) {
  use text <- decode.then(decode.string)
  let #(line, place) = case string.split_once(text, "/") {
    Ok(#(line, place)) -> #(line, "/" <> place)
    Error(Nil) -> #(text, "")
  }
  case int.parse(line) {
    Ok(line) -> decode.success(#(line, place))
    Error(Nil) -> decode.failure(#(0, ""), "a line and a place")
  }
}

const mark_characters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"

fn is_mark(mark: String) -> Bool {
  string.length(mark) >= 2
  && string.length(mark) <= 40
  && list.all(string.to_graphemes(mark), string.contains(mark_characters, _))
}

/// Whether the calls depend on each other.
pub fn is_plan(lines: List(Line)) -> Bool {
  list.any(lines, fn(line) { line.takes != [] || line.expects != [] })
}

/// Why a plan cannot be carried out as a person would read it: one mark in one
/// line of it.
pub type PlanProblem {
  PlanProblem(line: Int, mark: String, problem: MarkProblem)
}

/// What is wrong with a mark.
pub type MarkProblem {
  InsideAnotherMark
  NotInArguments
  /// What anybody may write into a page must not choose a receiver.
  FromCallWithoutQuestion
  NotFromEarlierLine
}

/// For the model that wrote the plan.
pub fn plan_problem_to_string(problem: PlanProblem) -> String {
  let PlanProblem(line:, mark:, problem:) = problem
  let why = case problem {
    InsideAnotherMark -> "is a part of another mark"
    NotInArguments -> "does not stand in the arguments"
    FromCallWithoutQuestion ->
      "comes from a call that asks nobody. Read it before you make the plan and write it out, so that the person sees it"
    NotFromEarlierLine -> "must come from an earlier line"
  }
  "line " <> int.to_string(line) <> ": " <> mark <> " " <> why
}

/// Whether a plan can be carried out as a person would read it. `asks` says which
/// tools ask a person.
pub fn check(
  lines: List(Line),
  asks: fn(String) -> Bool,
) -> Result(Nil, PlanProblem) {
  let numbered = list.index_map(lines, fn(line, index) { #(index + 1, line) })
  use #(number, line) <- list.try_each(numbered)
  use take <- list.try_each(line.takes)
  let bad = fn(problem) {
    Error(PlanProblem(line: number, mark: take.mark, problem:))
  }
  let inside =
    list.any(line.takes, fn(other) {
      other.mark != take.mark && string.contains(other.mark, take.mark)
    })
  use <- bool.guard(inside, bad(InsideAnotherMark))
  use <- bool.guard(!holds(line.arguments, take.mark), bad(NotInArguments))
  case list.key_find(numbered, take.from) {
    Ok(source) if take.from < number ->
      case asks(line.tool) && !asks(source.tool) {
        True -> bad(FromCallWithoutQuestion)
        False -> Ok(Nil)
      }
    _ -> bad(NotFromEarlierLine)
  }
}

fn holds(text: String, mark: String) -> Bool {
  case fill(text, [#(mark, value.Text(""))]) {
    Ok(other) -> other != text
    Error(_) -> False
  }
}

/// The arguments with the values in place of their marks. All at once, so a value
/// that looks like a mark stays what it is. A mark that is a whole text gives way
/// to a number or a truth value too.
pub fn fill(
  text: String,
  values: List(#(String, Value)),
) -> Result(String, json.DecodeError) {
  arguments.map_texts(text, fn(text) {
    case list.key_find(values, text) {
      Ok(value) -> value.to_json(value)
      Error(Nil) -> json.string(put(text, values))
    }
  })
}

fn put(text: String, values: List(#(String, Value))) -> String {
  case values {
    [] -> text
    [#(mark, value), ..rest] ->
      string.split(text, mark)
      |> list.map(put(_, rest))
      |> string.join(value.to_text(value))
  }
}

/// What the person reads of a line, beside its number.
pub fn show(line: Line) -> String {
  let of = fn(place, whole) {
    case place {
      "" -> whole
      _ -> place <> " of " <> whole
    }
  }
  let takes =
    list.map(line.takes, fn(take) {
      let answer = "the answer to " <> int.to_string(take.from)
      take.mark <> " is " <> of(take.place, answer)
    })
  let expects =
    list.map(line.expects, fn(expect) {
      "goes on only if "
      <> of(expect.place, "the answer")
      <> " is "
      <> json.to_string(value.to_json(expect.value))
    })
  [line.tool <> " " <> line.arguments, ..list.append(takes, expects)]
  |> string.join("\n   ")
}

/// Characters of a value that a call takes from an answer.
const longest = 200

/// The values that later lines take from this answer. One that is not there or
/// too long is left out, and the line that needs it stops.
pub fn found(answer: String, wanted: List(String)) -> List(#(String, Value)) {
  list.filter_map(wanted, fn(place) {
    use value <- result.try(
      value.at(answer, place) |> result.replace_error(Nil),
    )
    let text = value.to_text(value)
    case text != "" && string.length(text) <= longest && value.one_line(text) {
      True -> Ok(#(place, value))
      False -> Error(Nil)
    }
  })
}

/// What the answer does not hold, although the line expects it.
pub type Unmet {
  Unmet(expect: Expect, found: Result(Value, value.NoValue))
}

/// Whether the answer holds all that the line expects.
pub fn meets(answer: String, expects: List(Expect)) -> Result(Nil, Unmet) {
  use expect <- list.try_each(expects)
  let found = value.at(answer, expect.place)
  use <- bool.guard(found == Ok(expect.value), Ok(Nil))
  Error(Unmet(expect:, found:))
}

/// For the model that made the plan.
pub fn unmet_to_string(unmet: Unmet) -> String {
  let Unmet(expect:, found:) = unmet
  let place = case expect.place {
    "" -> "the answer"
    place -> place
  }
  let instead = case found {
    Ok(value) ->
      " is "
      <> string.slice(json.to_string(value.to_json(value)), 0, longest)
      <> " and not "
    Error(value.NothingThere) | Error(value.NotSimple) ->
      " is not there or no simple value. Expected "
  }
  place <> instead <> json.to_string(value.to_json(expect.value))
}
