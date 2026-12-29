//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/coding-agent/src/tools/tool-timeouts.ts, commit 268d05b.
//// packages/coding-agent/src/edit/schemas.ts, commit 268d05b.
////
//// What a model may ask of the base tools, and how its arguments are checked.

import agent_loop/ports.{type ToolCall}
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string

/// A checked call. Every default is filled in and every number is within its
/// limits.
pub type Request {
  Read(path: String, offset: Int, limit: Int)
  Search(
    pattern: String,
    path: String,
    glob: Option(String),
    letter_case: LetterCase,
    limit: Int,
  )
  Write(path: String, content: String)
  Edit(path: String, old: String, new: String)
  Bash(command: String, seconds: Int)
  /// `bash` in the background.
  Start(command: String)
  Processes
  Output(id: Int)
  Await(id: Int, seconds: Int)
  Kill(id: Int)
}

/// Whether a search tells capital letters from small ones.
pub type LetterCase {
  MatchCase
  IgnoreCase
}

/// Lines that one read gives, unless the call says otherwise.
pub const read_lines = 3000

/// Matches that one search gives, unless the call says otherwise.
pub const search_matches = 100

/// A call may not ask for more matches.
pub const search_matches_limit = 1000

/// Time limit of a bash command, unless the call says otherwise.
pub const bash_seconds = 300

/// A call may not ask for more time.
pub const bash_seconds_limit = 600

/// A wait is one command, so it ends before the longest of them does.
pub const wait_seconds_limit = 590

pub const wait_seconds = 60

/// The largest number a shell can count with.
const offset_limit = 1_000_000_000

/// Why a call asks for nothing that a sandbox could do.
pub type InvalidCall {
  UnknownTool(name: String)
  InvalidArguments(json.DecodeError)
  EmptyCommand
  /// An edit whose old and new texts are equal.
  NothingToChange
}

/// What to tell the model.
pub fn invalid_call_to_string(invalid: InvalidCall) -> String {
  case invalid {
    UnknownTool(name:) -> "unknown tool \"" <> name <> "\""
    InvalidArguments(error) -> problem(error)
    EmptyCommand -> "the command is empty"
    NothingToChange -> "old_text and new_text are equal: nothing to change"
  }
}

/// Checks the arguments that the model wrote. Nothing has run when it fails.
pub fn parse(call: ToolCall) -> Result(Request, InvalidCall) {
  use decoder <- result.try(case call.name {
    "read" -> Ok(read())
    "search" -> Ok(search())
    "write" -> Ok(write())
    "edit" -> Ok(edit())
    "bash" -> Ok(bash())
    "process" -> Ok(process())
    name -> Error(UnknownTool(name:))
  })
  use request <- result.try(
    json.parse(call.arguments, decoder) |> result.map_error(InvalidArguments),
  )
  case request {
    Edit(old:, new:, ..) if old == new -> Error(NothingToChange)
    Bash(command:, ..) ->
      case string.trim(command) {
        "" -> Error(EmptyCommand)
        _ -> Ok(request)
      }
    Read(..)
    | Search(..)
    | Write(..)
    | Edit(..)
    | Start(..)
    | Processes
    | Output(..)
    | Await(..)
    | Kill(..) -> Ok(request)
  }
}

/// Only a valid foreground bash request whose exact prefix the launcher reads.
pub fn keyed_command(call: ToolCall) -> Option(#(String, Int)) {
  use <- bool.guard(call.name != "bash", None)
  case parse(call) {
    Ok(Bash(command:, seconds:)) ->
      case
        string.code_unit_size(command) <= command_limit
        && string.starts_with(command, keyed_prefix)
      {
        True -> option.Some(#(command, seconds))
        False -> None
      }
    Error(_)
    | Ok(Read(..))
    | Ok(Search(..))
    | Ok(Write(..))
    | Ok(Edit(..))
    | Ok(Start(..))
    | Ok(Processes)
    | Ok(Output(..))
    | Ok(Await(..))
    | Ok(Kill(..)) -> None
  }
}

pub const keyed_prefix = "kumonren-get "

pub const command_limit = 100_000

fn problem(error: json.DecodeError) -> String {
  case error {
    json.UnableToDecode(errors) ->
      list.map(errors, fn(error) {
        let decode.DecodeError(expected:, found:, path:) = error
        "invalid argument "
        <> string.join(path, ".")
        <> ": expected "
        <> expected
        <> ", found "
        <> found
      })
      |> string.join("; ")
    json.UnexpectedEndOfInput
    | json.UnexpectedByte(_)
    | json.UnexpectedSequence(_) -> "the arguments are not valid JSON"
  }
}

fn read() -> Decoder(Request) {
  use path <- decode.field("path", filled())
  use offset <- optional("offset", 1, between(1, offset_limit))
  use limit <- optional("limit", read_lines, between(1, read_lines))
  decode.success(Read(path:, offset:, limit:))
}

fn search() -> Decoder(Request) {
  use pattern <- decode.field("pattern", filled())
  use path <- optional("path", ".", filled())
  use glob <- optional("glob", None, decode.map(filled(), option.Some))
  use letter_case <- optional(
    "ignore_case",
    MatchCase,
    decode.map(decode.bool, fn(ignore) {
      case ignore {
        True -> IgnoreCase
        False -> MatchCase
      }
    }),
  )
  use limit <- optional(
    "limit",
    search_matches,
    between(1, search_matches_limit),
  )
  decode.success(Search(pattern:, path:, glob:, letter_case:, limit:))
}

fn write() -> Decoder(Request) {
  use path <- decode.field("path", filled())
  use content <- decode.field("content", text())
  decode.success(Write(path:, content:))
}

fn edit() -> Decoder(Request) {
  use path <- decode.field("path", filled())
  use old <- decode.field("old_text", filled())
  use new <- decode.field("new_text", text())
  decode.success(Edit(path:, old:, new:))
}

fn bash() -> Decoder(Request) {
  use command <- decode.field("command", filled())
  use seconds <- optional(
    "timeout",
    bash_seconds,
    between(1, bash_seconds_limit),
  )
  use background <- optional("background", False, decode.bool)
  decode.success(case background {
    True -> Start(command:)
    False -> Bash(command:, seconds:)
  })
}

fn process() -> Decoder(Request) {
  use action <- decode.field("action", filled())
  let id = fn(next: fn(Int) -> Request) {
    use id <- decode.field("id", between(1, offset_limit))
    decode.success(next(id))
  }
  case action {
    "list" -> decode.success(Processes)
    "read" -> id(Output)
    "stop" -> id(Kill)
    "wait" -> {
      use seconds <- optional(
        "timeout",
        wait_seconds,
        between(1, wait_seconds_limit),
      )
      id(Await(_, seconds))
    }
    _ -> decode.failure(Processes, "list, read, wait or stop")
  }
}

/// Models write `null` for an argument they leave out.
fn optional(
  name: String,
  default: a,
  decoder: Decoder(a),
  next: fn(a) -> Decoder(b),
) -> Decoder(b) {
  let decoder =
    decode.optional(decoder) |> decode.map(option.unwrap(_, default))
  decode.optional_field(name, default, decoder, next)
}

/// The path that a call of `view_image` names.
pub fn parse_path(call: ToolCall) -> Result(String, InvalidCall) {
  json.parse(call.arguments, {
    use path <- decode.field("path", filled())
    decode.success(path)
  })
  |> result.map_error(InvalidArguments)
}

/// No argument of a program can hold the null character.
fn text() -> Decoder(String) {
  use text <- decode.then(decode.string)
  case string.contains(text, "\u{0000}") {
    True -> decode.failure("", "text without the null character")
    False -> decode.success(text)
  }
}

fn filled() -> Decoder(String) {
  use text <- decode.then(text())
  case text {
    "" -> decode.failure("", "text that is not empty")
    _ -> decode.success(text)
  }
}

fn between(low: Int, high: Int) -> Decoder(Int) {
  use number <- decode.then(decode.int)
  case number >= low && number <= high {
    True -> decode.success(number)
    False ->
      decode.failure(
        low,
        "a number from " <> int.to_string(low) <> " to " <> int.to_string(high),
      )
  }
}
