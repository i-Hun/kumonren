//// The files of a conversation: what its person attached and what its agent gave
//// them. A file belongs to one session and is never changed, only removed. Its
//// content is an object of the bucket. Who may use a session is the question of
//// the caller.

import files/domain.{type NewFile}
import files/erase/sql as erase_sql
import files/keep_file/handler as keep_file
import files/keep_file/postgres as keep_postgres
import files/list_objects/postgres as objects_postgres
import files/ports
import files/read_file/postgres as read_postgres
import files/remove_file/postgres as remove_postgres
import files/store
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import objects.{type Bucket}
import pog
import storage

/// A file without its content. `turn_id` says which turn gave it to the person;
/// without one the person attached it.
pub type File =
  domain.File

/// The name of a file and its content.
pub type Whole =
  read_postgres.Whole

/// Whether the limit of the person holds for a file.
pub type Limit =
  keep_file.Limit

pub const limited = keep_file.Limited

/// For what is paid already. Ask `has_room` before the payment.
pub const paid = keep_file.Paid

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

/// A file whose content is in the bucket and which no conversation has yet.
pub opaque type Uploaded {
  Uploaded(new: NewFile, object: String, limit: Limit)
  AlreadyKept(File)
}

/// Keeps a file that the person attached. Not inside a transaction.
pub fn attach(
  database: pog.Connection,
  bucket: Bucket,
  session_id session_id: String,
  person_id person_id: String,
  name name: String,
  content content: BitArray,
) -> Result(File, Refusal) {
  use uploaded <- result.try(upload(
    database,
    bucket,
    session_id:,
    person_id:,
    turn_id: None,
    name:,
    content:,
    limit: limited,
  ))
  use transaction <- storage.transaction(database, on_failure: failure)
  keep(transaction, uploaded)
}

/// Whether the person may keep so many bytes more now.
pub fn has_room(
  database: pog.Connection,
  person_id person_id: String,
  bytes bytes: Int,
) -> Result(Bool, Refusal) {
  keep_postgres.open(database)
  |> keep_file.has_room(person_id, bytes)
  |> result.map_error(store_refusal)
}

/// The first half of keeping a file: whether it may be kept, and its content into
/// the bucket. Not inside a transaction. Without a `keep` the content is deleted
/// again after a day. With a turn it is a file that the agent gives to the
/// person, and its name may be a path.
pub fn upload(
  database: pog.Connection,
  bucket: Bucket,
  session_id session_id: String,
  person_id person_id: String,
  turn_id turn_id: Option(String),
  name name: String,
  content content: BitArray,
  limit limit: Limit,
) -> Result(Uploaded, Refusal) {
  use checked <- result.try(
    keep_postgres.open(database)
    |> keep_file.check(
      limit,
      session_id:,
      person_id:,
      turn_id:,
      name:,
      content:,
    )
    |> result.map_error(keep_refusal),
  )
  stored(database, bucket, checked, limit, content)
}

/// Attaches a file of one conversation to another one under the same id, so
/// that a removal finds it there. `None` when there is no such file. Not inside
/// a transaction.
pub fn copy(
  database: pog.Connection,
  bucket: Bucket,
  from from: String,
  file_id file_id: String,
  to to: String,
  person_id person_id: String,
) -> Result(Option(File), Refusal) {
  use found <- result.try(read(database, bucket, session_id: from, file_id:))
  case found {
    None -> Ok(None)
    Some(whole) -> {
      use new <- result.try(
        domain.new_file(to, person_id, None, whole.name, whole.content)
        |> result.map_error(fn(why) { keep_refusal(keep_file.Rejected(why)) }),
      )
      use checked <- result.try(
        keep_postgres.open(database)
        |> keep_file.check_new(domain.with_id(new, file_id))
        |> result.map_error(keep_refusal),
      )
      use uploaded <- result.try(stored(
        database,
        bucket,
        checked,
        limited,
        whole.content,
      ))
      use transaction <- storage.transaction(database, on_failure: failure)
      keep(transaction, uploaded) |> result.map(Some)
    }
  }
}

fn stored(
  database: pog.Connection,
  bucket: Bucket,
  checked: keep_file.Checked,
  limit: Limit,
  content: BitArray,
) -> Result(Uploaded, Refusal) {
  case checked {
    keep_file.There(file) -> Ok(AlreadyKept(file))
    keep_file.New(new) ->
      objects.upload(database, bucket, content)
      |> store.object
      |> result.map(Uploaded(new, _, limit))
      |> result.map_error(store_refusal)
  }
}

/// The second half. The caller of a file with a turn has locked the turn in this
/// transaction.
pub fn keep(
  transaction: pog.Connection,
  uploaded: Uploaded,
) -> Result(File, Refusal) {
  case uploaded {
    AlreadyKept(file) -> Ok(file)
    Uploaded(new:, object:, limit:) -> {
      use store <- result.try(
        keep_postgres.locked(transaction, new.person_id)
        |> result.map_error(store_refusal),
      )
      keep_file.keep(store, limit, new, object)
      |> result.map_error(keep_refusal)
    }
  }
}

/// The files of a conversation, the oldest first.
pub fn list(
  database: pog.Connection,
  session_id session_id: String,
) -> Result(List(File), Refusal) {
  read_postgres.list(database, session_id) |> result.map_error(store_refusal)
}

/// `None` when the conversation has no such file, whatever other conversations
/// have.
pub fn read(
  database: pog.Connection,
  bucket: Bucket,
  session_id session_id: String,
  file_id file_id: String,
) -> Result(Option(Whole), Refusal) {
  read_postgres.whole(database, bucket, session_id, file_id)
  |> result.map_error(store_refusal)
}

/// Deletes a file and leaves its content to `objects.sweep`. `False` when there
/// was none.
pub fn remove(
  database: pog.Connection,
  session_id session_id: String,
  file_id file_id: String,
) -> Result(Bool, Refusal) {
  use transaction <- storage.transaction(database, on_failure: failure)
  remove_postgres.remove(transaction, session_id, file_id)
  |> result.map_error(store_refusal)
}

/// As `remove`, for a file of a card. Its copies in the runs go with it,
/// unless another card has the same file.
pub fn remove_card_file(
  database: pog.Connection,
  card card: String,
  file_id file_id: String,
) -> Result(Bool, Refusal) {
  use transaction <- storage.transaction(database, on_failure: failure)
  remove_postgres.remove_of_card(transaction, card, file_id)
  |> result.map_error(store_refusal)
}

/// The names of the objects that hold the content of all files, for a copy of
/// the bucket.
pub fn object_names(database: pog.Connection) -> Result(List(String), Refusal) {
  objects_postgres.names(database) |> result.map_error(store_refusal)
}

fn keep_refusal(refusal: keep_file.Refusal) -> Refusal {
  case refusal {
    keep_file.Rejected(domain.InvalidName) -> InvalidName
    keep_file.Rejected(domain.Empty) -> Empty
    keep_file.Rejected(domain.TooLarge) -> TooLarge
    keep_file.NoRoom -> NoRoom
    keep_file.NotStored(error) -> store_refusal(error)
  }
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

/// Deletes all files of these conversations in the transaction of the caller and
/// leaves their content to `objects.sweep`.
pub fn erase(
  transaction: pog.Connection,
  session_ids: List(String),
) -> Result(Nil, storage.Failure) {
  use erased <- result.try(
    erase_sql.erase_files(transaction, session_ids)
    |> result.map_error(storage.failure),
  )
  use row <- list.try_each(erased.rows)
  objects.drop(transaction, row.object) |> result.map_error(not_dropped)
}

/// Deletes what a person attached to cards, on every board, with the copies.
pub fn erase_card_files(
  transaction: pog.Connection,
  person_id: String,
) -> Result(Nil, storage.Failure) {
  use erased <- result.try(
    erase_sql.erase_card_files(transaction, person_id)
    |> result.map_error(storage.failure),
  )
  use row <- list.try_each(erased.rows)
  objects.drop(transaction, row.object) |> result.map_error(not_dropped)
}

/// Every conversation with files. `quiet`: the newest is that many days old.
pub type Age {
  Age(session_id: String, quiet: Bool)
}

pub fn ages(
  database: pog.Connection,
  older_than_days older_than_days: Int,
) -> Result(List(Age), storage.Failure) {
  erase_sql.file_ages(database, older_than_days)
  |> result.map(fn(found) {
    list.map(found.rows, fn(row) { Age(row.session_id, row.quiet) })
  })
  |> result.map_error(storage.failure)
}

fn not_dropped(failure: objects.Failure) -> storage.Failure {
  case failure {
    objects.TryAgain -> storage.Unavailable
    objects.Failed(detail:) -> storage.Defect(detail)
  }
}

/// Can an immutable delivery contract use this exact name without rewriting it?
pub fn exact_name(name: String) -> Bool {
  !list.contains(["", ".", ".."], name) && domain.clean_name(name) == name
}
