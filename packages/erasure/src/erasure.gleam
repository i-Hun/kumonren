//// Public entry of the erasure module. Other packages import only this file.
////
//// It keeps what was erased: a restore of an older copy of the
//// database erases it again. It erases nothing itself, and no text of anybody
//// is in it.

import erasure/sql
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage

/// Whose content was erased: of a person by their id, or of one conversation
/// by the id of its session.
pub type Subject {
  Person(id: String)
  Conversation(session_id: String)
}

/// `erased_at` is in microseconds since 1970.
pub type Tombstone {
  Tombstone(subject: Subject, erased_at: Int)
}

/// The word of a kind of subject, as the table and a rights file hold it.
pub fn kind(subject: Subject) -> String {
  case subject {
    Person(..) -> "person"
    Conversation(..) -> "conversation"
  }
}

/// The id in a subject.
pub fn id(subject: Subject) -> String {
  case subject {
    Person(id) -> id
    Conversation(id) -> id
  }
}

/// The subject that these two words name.
pub fn subject(kind: String, id: String) -> Result(Subject, UnknownKind) {
  case kind {
    "person" -> Ok(Person(id))
    "conversation" -> Ok(Conversation(id))
    _ -> Error(UnknownKind(kind))
  }
}

pub type UnknownKind {
  UnknownKind(kind: String)
}

/// Writes down, in the transaction of the deletion, that it was done, with the
/// disks that are still to be removed.
pub fn record(
  transaction: pog.Connection,
  subject: Subject,
  disks disks: List(String),
) -> Result(Nil, storage.Failure) {
  sql.record(transaction, kind(subject), id(subject), 0, disks) |> done
}

/// Every erasure, the oldest first.
pub fn all(
  database: pog.Connection,
) -> Result(List(Tombstone), storage.Failure) {
  use found <- result.try(
    sql.list_tombstones(database) |> result.map_error(storage.failure),
  )
  list.try_map(found.rows, fn(row) {
    case subject(row.kind, row.subject) {
      Ok(subject) -> Ok(Tombstone(subject, row.erased_at))
      Error(UnknownKind(kind)) ->
        Error(storage.Defect("unknown kind of erasure: " <> kind))
    }
  })
}

/// The most recent erasure of this subject, if any.
pub fn last_erased(
  database: pog.Connection,
  subject: Subject,
) -> Result(Option(Int), storage.Failure) {
  use answer <- result.map(
    sql.last_erased(database, kind(subject), id(subject))
    |> result.map_error(storage.failure),
  )
  case answer.rows {
    [row, ..] -> Some(row.erased_at)
    [] -> None
  }
}

/// Whether this database holds that erasure, or a later one of the same
/// subject.
pub fn is_applied(
  database: pog.Connection,
  tombstone: Tombstone,
) -> Result(Bool, storage.Failure) {
  let Tombstone(subject:, erased_at:) = tombstone
  sql.is_applied(database, kind(subject), id(subject), erased_at)
  |> result.map(fn(found) { found.rows != [] })
  |> result.map_error(storage.failure)
}

/// The names of the sandboxes whose disks are still to be removed.
pub fn pending_disks(
  database: pog.Connection,
) -> Result(List(String), storage.Failure) {
  sql.pending_disks(database)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.disk }) })
  |> result.map_error(storage.failure)
}

/// The disk of this sandbox is gone.
pub fn disk_removed(
  database: pog.Connection,
  name: String,
) -> Result(Nil, storage.Failure) {
  storage.write(database, sql.disk_removed(_, name)) |> done
}

fn done(
  outcome: Result(value, pog.QueryError),
) -> Result(Nil, storage.Failure) {
  outcome |> result.replace(Nil) |> result.map_error(storage.failure)
}
