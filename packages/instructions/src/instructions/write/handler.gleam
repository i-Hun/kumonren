//// A person writes how their agent is to work: what the text may be, and when
//// it becomes a new version.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import instructions/write/postgres
import pog.{type Connection} as _

/// The most characters of one version, as PostgreSQL counts them.
pub const max_characters = 4000

/// `seen` is the number of the newest version that the person saw.
pub type Command {
  Command(person: String, text: String, seen: Int)
}

pub type Refusal {
  TooLong
  /// It holds a character that cannot be stored.
  NotText
  /// Somebody wrote a newer version than the one the person saw.
  Changed
  NotStored(postgres.StoreError)
}

/// The text in use writes nothing, so a call whose answer was lost may be sent
/// again.
pub fn handle(database: Connection, command: Command) -> Result(Nil, Refusal) {
  let text = string.trim(command.text)
  use <- bool.guard(string.contains(text, "\u{0000}"), Error(NotText))
  use <- bool.guard(
    list.length(string.to_utf_codepoints(text)) > max_characters,
    Error(TooLong),
  )
  use newest <- result.try(
    postgres.newest(database, command.person) |> result.map_error(NotStored),
  )
  use <- bool.guard(newest.text == text, Ok(Nil))
  use <- bool.guard(newest.number != command.seen, Error(Changed))
  case postgres.add(database, command.person, newest.number + 1, text) {
    Ok(postgres.Added) -> Ok(Nil)
    Ok(postgres.Taken) -> Error(Changed)
    Error(error) -> Error(NotStored(error))
  }
}
