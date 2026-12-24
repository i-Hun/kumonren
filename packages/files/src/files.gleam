//// The files of a conversation: what its person attached and what its agent gave
//// them. A file belongs to one session and is never changed, only removed. Who
//// may use a session is the question of the caller.

import files/domain
import files/keep_file/handler as keep_file
import files/keep_file/postgres as keep_postgres
import files/ports
import files/read_file/postgres as read_postgres
import files/remove_file/postgres as remove_postgres
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage

/// A file without its content. `turn_id` says which turn gave it to the person;
/// without one the person attached it.
pub type File =
  domain.File

/// The name of a file and its content.
pub type Whole =
  read_postgres.Whole

pub type Refusal {
  InvalidName
  Empty
  TooLarge
  /// The person keeps as much as they may.
  NoRoom
  TryAgain
  Failed(detail: String)
}

/// Bytes of one file.
pub const byte_limit = domain.byte_limit

/// Bytes of all files of one person.
pub const person_limit = domain.person_limit

/// Files of one message.
pub const message_limit = domain.message_limit

/// Keeps a file that the person attached.
pub fn attach(
  db: pog.Connection,
  session_id session_id: String,
  person_id person_id: String,
  name name: String,
  content content: BitArray,
) -> Result(File, Refusal) {
  use tx <- storage.transaction(db, on_failure: failure)
  keep(tx, session_id, person_id, None, name, content)
}

/// Keeps a file that the agent gives to the person. The caller has locked the
/// turn in this transaction. The name may be a path.
pub fn give(
  tx: pog.Connection,
  session_id session_id: String,
  person_id person_id: String,
  turn_id turn_id: String,
  name name: String,
  content content: BitArray,
) -> Result(File, Refusal) {
  keep(tx, session_id, person_id, Some(turn_id), name, content)
}

fn keep(
  tx: pog.Connection,
  session_id: String,
  person_id: String,
  turn_id: Option(String),
  name: String,
  content: BitArray,
) -> Result(File, Refusal) {
  use store <- result.try(
    keep_postgres.locked(tx, person_id) |> result.map_error(store_refusal),
  )
  keep_file.handle(store, session_id:, person_id:, turn_id:, name:, content:)
  |> result.map_error(fn(refusal) {
    case refusal {
      keep_file.Rejected(domain.InvalidName) -> InvalidName
      keep_file.Rejected(domain.Empty) -> Empty
      keep_file.Rejected(domain.TooLarge) -> TooLarge
      keep_file.NoRoom -> NoRoom
      keep_file.NotStored(error) -> store_refusal(error)
    }
  })
}

/// The files of a conversation, the oldest first.
pub fn list(
  db: pog.Connection,
  session_id session_id: String,
) -> Result(List(File), Refusal) {
  read_postgres.list(db, session_id) |> result.map_error(store_refusal)
}

/// `None` when the conversation has no such file, whatever other conversations
/// have.
pub fn read(
  db: pog.Connection,
  session_id session_id: String,
  file_id file_id: String,
) -> Result(Option(Whole), Refusal) {
  read_postgres.whole(db, session_id, file_id)
  |> result.map_error(store_refusal)
}

/// Deletes a file and its content. `False` when there was none.
pub fn remove(
  db: pog.Connection,
  session_id session_id: String,
  file_id file_id: String,
) -> Result(Bool, Refusal) {
  remove_postgres.remove(db, session_id, file_id)
  |> result.map_error(store_refusal)
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}

fn failure(failure: storage.Failure) -> Refusal {
  case failure {
    storage.Unavailable -> TryAgain
    storage.Constraint(name:) -> Failed("constraint " <> name)
    storage.Defect(detail:) -> Failed(detail)
  }
}
