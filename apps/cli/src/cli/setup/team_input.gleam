//// Inputs for the team mode. Secrets never come from command arguments.

import cli/setup/world.{type Terminal}
import ffi
import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri.{type Uri}
import simplifile

pub type Inputs {
  Inputs(
    get: fn(String) -> Option(String),
    terminal: Terminal,
    interactive: Bool,
  )
}

pub type Problem {
  Missing(name: String)
  Invalid(name: String)
  SecretConflict(name: String)
  Unreadable(name: String)
  ProbeFailed(step: String)
  OutputRefused
  BadStatus
}

pub fn describe(problem: Problem) -> String {
  case problem {
    Missing(name) -> "Missing: " <> name <> "."
    Invalid(name) -> "Check the value of " <> name <> "."
    SecretConflict(name) ->
      "Set either " <> name <> " or " <> name <> "_FILE, not both."
    Unreadable(name) -> "Cannot read " <> name <> "."
    ProbeFailed(step) ->
      step <> ": no usable answer. Check the address, trust and credentials."
    OutputRefused ->
      "Cannot create the output directory or its files. Choose a new directory in an existing, writable parent."
    BadStatus -> "Cannot read the team setup status in this directory."
  }
}

/// Extra trust is passed only to the requests of this team command.
pub fn authorities(
  path: String,
) -> Result(#(ffi.Authorities, Option(String)), Problem) {
  let name = "KUMONREN_CA_FILE"
  case path {
    "" -> Ok(#(ffi.trust.system, None))
    _ -> {
      use pem <- result.try(
        simplifile.read(path) |> result.replace_error(Unreadable(name)),
      )
      use trust <- result.map(
        ffi.trust.from_pem(bit_array.from_string(pem))
        |> result.replace_error(Invalid(name)),
      )
      #(trust, Some(pem))
    }
  }
}

pub fn text(
  input: Inputs,
  name: String,
  prompt: String,
  default: String,
) -> String {
  case input.get(name), input.interactive {
    Some(value), _ -> value
    None, True -> read(input.terminal.ask(prompt <> ": "), default)
    None, False -> default
  }
}

pub fn required(value: String, name: String) -> Result(String, Problem) {
  use <- bool.guard(value == "", Error(Missing(name)))
  use <- bool.guard(!single_line(value), Error(Invalid(name)))
  Ok(value)
}

pub fn secret(
  input: Inputs,
  name: String,
  prompt: String,
  default: String,
) -> Result(String, Problem) {
  let file_name = name <> "_FILE"
  use found <- result.try(case input.get(name), input.get(file_name) {
    Some(_), Some(_) -> Error(SecretConflict(name))
    Some(value), None -> Ok(value)
    None, Some(path) ->
      simplifile.read(path)
      |> result.map(fn(value) {
        case string.ends_with(value, "\r\n"), string.ends_with(value, "\n") {
          True, _ -> string.drop_end(value, 2)
          False, True -> string.drop_end(value, 1)
          False, False -> value
        }
      })
      |> result.replace_error(Unreadable(file_name))
    None, None if input.interactive ->
      input.terminal.secret(prompt <> " (hidden): ")
      |> result.map(fn(value) {
        case value {
          "" -> default
          value -> value
        }
      })
      |> result.replace_error(Missing(name))
    None, None -> Ok(default)
  })
  required(found, name)
}

pub fn selection(
  input: Inputs,
  name: String,
  prompt: String,
  default: String,
  choices: List(String),
) -> Result(String, Problem) {
  let value = text(input, name, prompt, default)
  use <- bool.guard(!list.contains(choices, value), Error(Invalid(name)))
  Ok(value)
}

pub fn number(
  input: Inputs,
  name: String,
  prompt: String,
  default: String,
  max: Int,
) -> Result(Int, Problem) {
  use value <- result.try(required(text(input, name, prompt, default), name))
  checked(value, name, max)
}

fn checked(value: String, name: String, max: Int) -> Result(Int, Problem) {
  case int.parse(value) {
    Ok(number) if number > 0 && number <= max -> Ok(number)
    _ -> Error(Invalid(name))
  }
}

/// The setting with its number, or nothing: nobody needs to set it.
pub fn optional_number(
  input: Inputs,
  name: String,
  prompt: String,
  max: Int,
) -> Result(List(#(String, Int)), Problem) {
  case text(input, name, prompt, "") {
    "" -> Ok([])
    value -> {
      use number <- result.map(checked(value, name, max))
      [#(name, number)]
    }
  }
}

fn read(from: Result(String, error), default: String) -> String {
  case result.map(from, string.trim) {
    Ok(value) if value != "" -> value
    _ -> default
  }
}

pub fn single_line(value: String) -> Bool {
  list.all(string.to_utf_codepoints(value), fn(point) {
    let code = string.utf_codepoint_to_int(point)
    code >= 32 && { code < 127 || code > 159 }
  })
}

/// No userinfo, fragments, queries, or ambiguous representations of the host.
pub fn address(
  value: String,
  name: String,
  https: Bool,
) -> Result(Uri, Problem) {
  use _ <- result.try(required(value, name))
  use <- bool.guard(
    !list.all(string.to_utf_codepoints(value), fn(point) {
      let code = string.utf_codepoint_to_int(point)
      code > 32 && code < 127 && code != 92
    }),
    Error(Invalid(name)),
  )
  case uri.parse(value) {
    Ok(
      uri.Uri(
        scheme: Some(scheme),
        host: Some(host),
        userinfo: None,
        query: None,
        fragment: None,
        port:,
        ..,
      ) as address,
    )
      if scheme == "https" || { !https && scheme == "http" }
    -> {
      let valid_port =
        option.unwrap(port, 443) > 0 && option.unwrap(port, 443) <= 65_535
      use <- bool.guard(
        !valid_port
          || host == ""
          || !within(
          host,
          "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-",
        ),
        Error(Invalid(name)),
      )
      Ok(address)
    }
    _ -> Error(Invalid(name))
  }
}

pub fn within(value: String, allowed: String) -> Bool {
  list.all(string.to_graphemes(value), string.contains(allowed, _))
}
