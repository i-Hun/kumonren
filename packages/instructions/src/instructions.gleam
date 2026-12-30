//// How a person wants their agent to work: tone, language, habits.
//// One text for each person, kept in versions. It is advice to the model and
//// gives no right: the hub never reads it to decide anything.

import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import instructions/erase/sql as erasing
import instructions/read/postgres as read
import instructions/write/handler as write_handler
import instructions/write/postgres as write_postgres
import pog
import storage

/// The most characters of one version.
pub const max_characters = write_handler.max_characters

/// An empty `text` says that the person took their instructions away.
pub type Version {
  Version(number: Int, text: String, written_at: Timestamp)
}

/// Why nothing was written.
pub type Refusal {
  TooLong
  /// It holds a character that cannot be stored.
  NotText
  /// Somebody wrote a newer version than the one the person saw.
  Changed
  /// The outcome is unknown. The same call may be sent again.
  Unavailable
  Failed(detail: String)
}

/// Puts `text` into use for this person, as a new version. `seen` is the number
/// of the newest version that they saw, 0 when there was none. The text in use
/// writes nothing. The caller checks that `person` is the one who asks.
pub fn write(
  database: pog.Connection,
  person person: String,
  text text: String,
  seen seen: Int,
) -> Result(Nil, Refusal) {
  write_handler.handle(
    write_postgres.store(database),
    write_handler.Command(person:, text:, seen:),
  )
  |> result.map_error(refusal)
}

/// Strict compare-and-set for a caller that keeps the exact managed version.
/// Unlike a human restoring the same text, it never adopts a newer version.
pub fn write_reviewed(
  database: pog.Connection,
  person person: String,
  text text: String,
  seen seen: Int,
) -> Result(Int, Refusal) {
  write_handler.reviewed(
    write_postgres.store(database),
    write_handler.Command(person:, text:, seen:),
  )
  |> result.map_error(refusal)
}

/// Zero when the person has never written instructions.
pub fn current_number(
  database: pog.Connection,
  person person: String,
) -> Result(Int, Refusal) {
  write_postgres.store(database).newest(person)
  |> result.map(fn(version) { version.number })
  |> result.map_error(store_error)
}

fn refusal(refusal: write_handler.Refusal) -> Refusal {
  case refusal {
    write_handler.TooLong -> TooLong
    write_handler.NotText -> NotText
    write_handler.Changed -> Changed
    write_handler.NotStored(error) -> store_error(error)
  }
}

fn store_error(error: write_handler.StoreError) -> Refusal {
  case error {
    write_handler.Unavailable -> Unavailable
    write_handler.Broken(detail) -> Failed(detail)
  }
}

/// Deletes every version of a person, when their content is erased.
pub fn erase(
  transaction: pog.Connection,
  person person: String,
) -> Result(Nil, storage.Failure) {
  erasing.erase_versions(transaction, person)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// The newest 50 versions of a person, the one in use first.
pub fn recent(
  database: pog.Connection,
  person person: String,
) -> Result(List(Version), storage.Failure) {
  read.recent(database, person) |> result.map(list.map(_, version_of))
}

/// The version that was in use at `moment`, when the person had written one.
pub fn in_use_at(
  database: pog.Connection,
  person person: String,
  moment moment: Timestamp,
) -> Result(Option(Version), storage.Failure) {
  read.in_use_at(database, person, moment)
  |> result.map(option.map(_, version_of))
}

pub fn version(
  database: pog.Connection,
  person person: String,
  number number: Int,
) -> Result(Option(Version), storage.Failure) {
  read.of_number(database, person, number)
  |> result.map(option.map(_, version_of))
}

fn version_of(row: read.Row) -> Version {
  let #(number, text, written_at) = row
  Version(number:, text:, written_at:)
}
