//// Slice: keep a file of a conversation. A repeat of the same file changes
//// nothing and is allowed even when the person has no room left. The content
//// goes into the bucket between `check` and `keep`.

import files/domain.{type File, type Invalid, type NewFile}
import files/ports.{type Store, type StoreError}
import gleam/bool
import gleam/option.{type Option}
import gleam/result

pub type Refusal {
  Rejected(Invalid)
  /// The person keeps as much as they may.
  NoRoom
  NotStored(StoreError)
}

pub type Checked {
  There(File)
  New(NewFile)
}

/// Whether the limit of the person holds for a file.
pub type Limit {
  Limited
  /// It is paid already: to refuse it now would lose the money.
  Paid
}

/// Whether the person may keep so many bytes more.
pub fn has_room(
  store: Store,
  person_id: String,
  bytes: Int,
) -> Result(Bool, StoreError) {
  use used <- result.map(store.used(person_id))
  used + bytes <= domain.person_limit
}

/// What would be refused anyway is not uploaded.
pub fn check(
  store: Store,
  limit: Limit,
  session_id session_id: String,
  person_id person_id: String,
  turn_id turn_id: Option(String),
  name name: String,
  content content: BitArray,
) -> Result(Checked, Refusal) {
  use new <- result.try(
    domain.new_file(session_id:, person_id:, turn_id:, name:, content:)
    |> result.map_error(Rejected),
  )
  look(store, limit, new)
}

/// As `check`, for a file whose id is already chosen.
pub fn check_new(store: Store, new: NewFile) -> Result(Checked, Refusal) {
  look(store, Limited, new)
}

/// Looks once more, because others wrote since `check`. The store is the one of
/// a person whom no other writer holds now.
pub fn keep(
  store: Store,
  limit: Limit,
  new: NewFile,
  object: String,
) -> Result(File, Refusal) {
  use checked <- result.try(look(store, limit, new))
  case checked {
    There(file) -> Ok(file)
    New(new) ->
      store.add(new, object)
      |> result.replace(new.file)
      |> result.map_error(NotStored)
  }
}

fn look(store: Store, limit: Limit, new: NewFile) -> Result(Checked, Refusal) {
  use there <- result.try(store.has(new) |> result.map_error(NotStored))
  use <- bool.guard(there, Ok(There(new.file)))
  use <- bool.guard(limit == Paid, Ok(New(new)))
  use room <- result.try(
    has_room(store, new.person_id, new.file.bytes)
    |> result.map_error(NotStored),
  )
  use <- bool.guard(!room, Error(NoRoom))
  Ok(New(new))
}
