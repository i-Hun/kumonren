//// A list of calls, and what makes a plan of it: a line may take values from the
//// answers of earlier lines and say what its own answer must hold. Pure.

import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_calls/arguments
import mcp_calls/readable
import mcp_calls/value.{type Value}

pub type Line {
  Line(
    /// As it stands in the file.
    text: String,
    tool: String,
    arguments: String,
    takes: List(Take),
    expects: List(Expect),
    wait: Option(Wait),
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

/// The call is made again while the value at `place` is one of these, but not for
/// more than so many minutes.
pub type Wait {
  Wait(place: String, values: List(Value), minutes: Int)
}

const shape =
  "{\"tool\": string, \"arguments\": object}, with numbers of up to 15 digits and no large exponent, and for a plan \"with\": {\"MARK\": \"LINE/place\"} \"expect\": {\"/place\": value} and \"while\": {\"/place\": [value, ...]} with \"minutes\": number"

const fields = ["tool", "arguments", "with", "expect", "while", "minutes"]

/// Reads a list of calls, one on each line that is not blank. The error says
/// which line is wrong.
pub fn read(text: String) -> Result(List(Line), String) {
  string.split(text, "\n")
  |> list.index_map(fn(line, index) { #(index + 1, line) })
  |> list.filter(fn(line) { string.trim(line.1) != "" })
  |> list.try_map(fn(line) {
    read_line(line.1)
    |> result.replace_error(
      "line " <> int.to_string(line.0) <> " must be " <> shape,
    )
  })
}

pub fn read_line(text: String) -> Result(Line, Nil) {
  use #(tool, arguments) <- result.try(arguments.read_call(text))
  let decoder = {
    // A check with a typing error would be no check.
    use names <- decode.then(decode.dict(decode.string, decode.dynamic))
    use takes <- decode.optional_field("with", [], pairs(take()))
    use expects <- decode.optional_field("expect", [], pairs(value.decoder()))
    use wait <- decode.optional_field(
      "while",
      [],
      pairs(decode.list(value.decoder())),
    )
    use minutes <- decode.optional_field("minutes", 0, decode.int)
    let known = list.all(dict.keys(names), list.contains(fields, _))
    decode.success(#(known, takes, expects, #(wait, minutes)))
  }
  use #(known, takes, expects, wait) <- result.try(
    json.parse(text, decoder) |> result.replace_error(Nil),
  )
  let takes = list.map(takes, fn(take) { Take(take.0, take.1.0, take.1.1) })
  let expects = list.map(expects, fn(expect) { Expect(expect.0, expect.1) })
  use wait <- result.try(case wait {
    #([], 0) -> Ok(None)
    #([#(place, [_, ..] as values)], minutes) if minutes > 0 ->
      Ok(Some(Wait(place:, values:, minutes:)))
    _ -> Error(Nil)
  })
  let places =
    list.flatten([
      list.map(takes, fn(take) { take.place }),
      list.map(expects, fn(expect) { expect.place }),
      option.map(wait, fn(wait) { [wait.place] }) |> option.unwrap([]),
    ])
  let marks = list.map(takes, fn(take) { take.mark })
  case known && list.all(places, value.is_place) && list.all(marks, is_mark) {
    True -> Ok(Line(text:, tool:, arguments:, takes:, expects:, wait:))
    False -> Error(Nil)
  }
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
  list.any(lines, fn(line) {
    line.takes != [] || line.expects != [] || line.wait != None
  })
}

/// Why a plan cannot be carried out as a person would read it. `asks` says which
/// tools ask a person. A yes lasts for so many minutes.
pub fn check(
  lines: List(Line),
  asks: fn(String) -> Bool,
  minutes: Int,
) -> Result(Nil, String) {
  let waits = list.map(lines, minutes_of) |> int.sum
  use <- bool.guard(
    waits > 0 && waits >= minutes,
    Error(
      "the plan may wait for "
      <> int.to_string(waits)
      <> " minutes in all, which must be less than the "
      <> int.to_string(minutes)
      <> " that a yes lasts",
    ),
  )
  let numbered = list.index_map(lines, fn(line, index) { #(index + 1, line) })
  use #(number, line) <- list.try_each(numbered)
  let at = "line " <> int.to_string(number) <> ": "
  use <- bool.guard(
    line.wait != None && asks(line.tool),
    Error(at <> "a call that a person allows is not made again and again"),
  )
  use take <- list.try_each(line.takes)
  let bad = fn(why) { Error(at <> take.mark <> " " <> why) }
  let inside =
    list.any(line.takes, fn(other) {
      other.mark != take.mark && string.contains(other.mark, take.mark)
    })
  use <- bool.guard(inside, bad("is a part of another mark"))
  use <- bool.guard(
    !holds(line.arguments, take.mark),
    bad("does not stand in the arguments"),
  )
  case list.key_find(numbered, take.from) {
    Ok(source) if take.from < number ->
      // What anybody may write into a page must not choose a receiver.
      case asks(line.tool) && !asks(source.tool) {
        True ->
          bad(
            "comes from a call that asks nobody. Read it before you make the plan and write it out, so that the person sees it",
          )
        False -> Ok(Nil)
      }
    _ -> bad("must come from an earlier line")
  }
}

fn minutes_of(line: Line) -> Int {
  case line.wait {
    Some(wait) -> wait.minutes
    None -> 0
  }
}

fn holds(text: String, mark: String) -> Bool {
  let other = fill(text, [#(mark, value.Text(""))])
  other != Ok(text) && other != Error(Nil)
}

/// The arguments with the values in place of their marks. All at once, so a value
/// that looks like a mark stays what it is. A mark that is a whole text gives way
/// to a number or a truth value too.
pub fn fill(
  text: String,
  values: List(#(String, Value)),
) -> Result(String, Nil) {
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

/// What the person reads of a line, beside its number. Only its first line begins
/// without spaces.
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
  let waits = case line.wait {
    None -> []
    Some(wait) -> [
      "looks again each minute, for up to "
      <> int.to_string(wait.minutes)
      <> " minutes, while "
      <> of(wait.place, "the answer")
      <> " is "
      <> {
        list.map(wait.values, fn(value) { json.to_string(value.to_json(value)) })
        |> string.join(" or ")
      },
    ]
  }
  // No argument begins with a star.
  let notes =
    list.flatten([takes, waits, expects])
    |> list.map(fn(note) { "* " <> note })
  let arguments = case line.arguments {
    "{}" -> []
    arguments -> readable.lines(arguments)
  }
  [line.tool, ..list.append(arguments, notes)]
  |> string.join("\n   ")
}

/// Characters of a value that a call takes from an answer.
const longest = 200

/// The values that later lines take from this answer. One that is not there or
/// too long is left out, and the line that needs it stops.
pub fn found(answer: String, wanted: List(String)) -> List(#(String, Value)) {
  list.filter_map(wanted, fn(place) {
    use value <- result.try(value.at(answer, place))
    let text = value.to_text(value)
    case text != "" && string.length(text) <= longest && value.one_line(text) {
      True -> Ok(#(place, value))
      False -> Error(Nil)
    }
  })
}

/// Why the line has to look again after this answer, if it has to. Without an
/// answer nobody knows more than before.
pub fn still(
  wait: Option(Wait),
  answer: Result(String, String),
) -> Option(String) {
  use wait <- option.then(wait)
  let found =
    result.replace_error(answer, Nil) |> result.try(value.at(_, wait.place))
  case answer, found {
    Error(_), _ -> Some("there was no answer")
    Ok(_), Ok(value) ->
      case list.contains(wait.values, value) {
        True ->
          Some(
            place_name(wait.place)
            <> " was still "
            <> json.to_string(value.to_json(value)),
          )
        False -> None
      }
    Ok(_), Error(Nil) -> None
  }
}

/// What the answer does not hold, although the line expects it.
pub fn failed(answer: String, expects: List(Expect)) -> Result(Nil, String) {
  use expect <- list.try_each(expects)
  let found = value.at(answer, expect.place)
  use <- bool.guard(found == Ok(expect.value), Ok(Nil))
  let place = place_name(expect.place)
  let instead = case found {
    Ok(value) ->
      " is "
      <> string.slice(json.to_string(value.to_json(value)), 0, longest)
      <> " and not "
    Error(Nil) -> " is not there or no simple value. Expected "
  }
  Error(place <> instead <> json.to_string(value.to_json(expect.value)))
}

fn place_name(place: String) -> String {
  case place {
    "" -> "the answer"
    place -> place
  }
}
