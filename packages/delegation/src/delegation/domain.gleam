//// Rules of a split: what may be asked. Pure: no database, clock, network or
//// process.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// Each part is a card, a conversation and a sandbox of its own.
const parts_limit = 50

const title_limit = 200

const instructions_limit = 20_000

/// One day.
const max_wait_minutes = 1440

/// What a split has to be, in words for whoever wrote it.
pub type Rule {
  Rule(text: String)
}

/// Title, instructions, agent and temporary role (empty when omitted).
pub type Fields =
  #(String, String, String, String)

pub fn nonempty(parts: List(a)) -> Result(Nil, Rule) {
  case parts {
    [] -> Error(Rule("there must be at least one part"))
    [_, ..] -> Ok(Nil)
  }
}

/// Each part is its title, instructions and agent.
pub fn check(parts: List(Fields), wait_minutes: Int) -> Result(Nil, Rule) {
  use Nil <- result.try(nonempty(parts))
  let most = "there must be at most " <> int.to_string(parts_limit) <> " parts"
  use <- bool.guard(
    when: list.length(parts) > parts_limit,
    return: Error(Rule(most)),
  )
  use <- bool.guard(
    when: wait_minutes < 1 || wait_minutes > max_wait_minutes,
    return: Error(Rule("the wait must be 1 to 1440 minutes")),
  )
  list.try_each(parts, fn(part) {
    use _ <- result.try(check_text(part.0, "a title", title_limit))
    use _ <- result.try(check_text(
      part.1,
      "the instructions",
      instructions_limit,
    ))
    case part.3 {
      "" -> Ok(Nil)
      role -> check_text(role, "the role", title_limit)
    }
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

pub fn digest(parts: List(Fields), wait_minutes: Int) -> String {
  // Old calls must still resume. A tagged, length-prefixed role cannot be
  // confused with another field or with the title of the following part.
  let texts =
    list.map(parts, fn(part) {
      let #(title, instructions, agent, role) = part
      let extra = case role {
        "" -> ""
        text -> "role:" <> sized(text)
      }
      sized(title) <> sized(instructions) <> sized(agent) <> extra
    })
  hash(int.to_string(wait_minutes) <> ":" <> string.concat(texts))
}

/// Outside the engine's `<turn>/<key>` namespace. The claim and the HTTP
/// retry key change on recovery, the recorded tool call id does not.
pub fn consultation_id(turn_id: String, call_id: String) -> String {
  "consult/" <> hash(sized(turn_id) <> call_id)
}

pub fn task_id(lead_turn_id: String, call_id: String, position: Int) -> String {
  "part-"
  <> hash(sized(lead_turn_id) <> sized(call_id) <> int.to_string(position))
}

/// Same key at delivery and when checking for its receipt.
pub fn notice_key(task_id: String, kind: String) -> String {
  hash(task_id <> "\n" <> kind)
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
