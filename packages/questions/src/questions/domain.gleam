//// Rules of a question: what may be asked and what counts as an answer. Pure:
//// no database, clock, network or process.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub const text_limit = 1000

pub const option_limit = 200

pub const answer_limit = 2000

/// One day.
pub const max_wait_seconds = 86_400

/// What a question or an answer has to be, in words for whoever wrote it.
pub type Rule {
  Rule(text: String)
}

pub fn check_question(
  text text: String,
  options options: List(String),
  fallback fallback: String,
  wait_seconds wait_seconds: Int,
) -> Result(Nil, Rule) {
  let count = list.length(options)
  let different = list.unique(list.map(options, plain))
  use _ <- result.try(check_text(text, "the question", text_limit))
  use <- bool.guard(
    when: count < 2 || count > 5,
    return: Error(Rule("there must be two to five options")),
  )
  use _ <- result.try(
    list.try_each(options, check_text(_, "an option", option_limit)),
  )
  use <- bool.guard(
    when: list.any(options, fn(option) {
      string.contains(option, "\n") || string.contains(option, "\r")
    }),
    return: Error(Rule("an option must be one line")),
  )
  use <- bool.guard(
    when: list.length(different) != count,
    return: Error(Rule("the options must differ")),
  )
  use <- bool.guard(
    when: !list.contains(options, fallback),
    return: Error(Rule("the default must be one of the options, word for word")),
  )
  use <- bool.guard(
    when: wait_seconds < 1 || wait_seconds > max_wait_seconds,
    return: Error(Rule("the wait must be 1 minute to 1 day")),
  )
  Ok(Nil)
}

pub fn check_answer(text: String) -> Result(Nil, Rule) {
  check_text(text, "the answer", answer_limit)
}

fn check_text(text: String, what: String, limit: Int) -> Result(Nil, Rule) {
  use <- bool.guard(
    when: string.trim(text) == "",
    return: Error(Rule(what <> " must not be empty")),
  )
  // PostgreSQL cannot store the zero character in a text.
  use <- bool.guard(
    when: string.contains(text, "\u{0000}"),
    return: Error(Rule(what <> " must not hold a null character")),
  )
  let most = " must have at most " <> int.to_string(limit) <> " characters"
  use <- bool.guard(
    when: list.length(string.to_utf_codepoints(text)) > limit,
    return: Error(Rule(what <> most)),
  )
  Ok(Nil)
}

/// The option that a person means by its text or its number, counted from 1. The
/// text comes first, because an option may be a number itself.
pub fn option_named(options: List(String), written: String) -> Option(String) {
  let wanted = plain(written)
  let number = int.parse(wanted) |> result.unwrap(0)
  case list.find(options, fn(option) { plain(option) == wanted }) {
    Ok(option) -> Some(option)
    Error(Nil) if number > 0 ->
      list.drop(options, number - 1) |> list.first |> option.from_result
    Error(Nil) -> None
  }
}

fn plain(text: String) -> String {
  string.lowercase(string.trim(text))
}

/// One question for one call of a turn.
pub fn id(turn_id: String, call_id: String) -> String {
  // The length keeps two different pairs from giving the same text.
  let size = bit_array.byte_size(<<turn_id:utf8>>)
  let parts = int.to_string(size) <> ":" <> turn_id <> call_id
  let hash = crypto.hash(crypto.Sha256, <<parts:utf8>>)
  prefix <> string.lowercase(bit_array.base16_encode(hash))
}

pub const prefix = "ask:"
