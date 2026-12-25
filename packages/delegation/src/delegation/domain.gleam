//// Rules of a split: what may be asked. Pure: no database, clock, network or
//// process.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/result
import gleam/string

const title_limit = 200

const instructions_limit = 20_000

/// One day.
const max_wait_minutes = 1440

/// What a split has to be, in words for whoever wrote it.
pub type Rule {
  Rule(text: String)
}

/// Each part is its title, instructions and agent.
pub fn check(
  parts: List(#(String, String, String)),
  wait_minutes: Int,
) -> Result(Nil, Rule) {
  let count = list.length(parts)
  use <- bool.guard(
    when: count < 2 || count > 4,
    return: Error(Rule("there must be two to four parts")),
  )
  use <- bool.guard(
    when: wait_minutes < 1 || wait_minutes > max_wait_minutes,
    return: Error(Rule("the wait must be 1 to 1440 minutes")),
  )
  list.try_each(parts, fn(part) {
    use _ <- result.try(check_text(part.0, "a title", title_limit))
    check_text(part.1, "the instructions", instructions_limit)
  })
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

pub fn digest(
  parts: List(#(String, String, String)),
  wait_minutes: Int,
) -> String {
  let texts =
    list.flat_map(parts, fn(part) { [part.0, part.1, part.2] })
    |> list.map(sized)
  hash(int.to_string(wait_minutes) <> ":" <> string.concat(texts))
}

pub fn task_id(lead_turn_id: String, position: Int) -> String {
  "part-" <> hash(sized(lead_turn_id) <> int.to_string(position))
}

/// The length keeps two different lists from giving the same text.
fn sized(text: String) -> String {
  int.to_string(bit_array.byte_size(<<text:utf8>>)) <> ":" <> text
}

fn hash(text: String) -> String {
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
}
