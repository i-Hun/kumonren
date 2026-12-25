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

/// What would be refused anyway is not uploaded.
pub fn check(
  store: Store,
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
  look(store, new)
}

/// Looks once more, because others wrote since `check`. The store is the one of
/// a person whom no other writer holds now.
pub fn keep(
  store: Store,
  new: NewFile,
  object: String,
) -> Result(File, Refusal) {
  use checked <- result.try(look(store, new))
  case checked {
    There(file) -> Ok(file)
    New(new) ->
      store.add(new, object)
      |> result.replace(new.file)
      |> result.map_error(NotStored)
  }
}

fn look(store: Store, new: NewFile) -> Result(Checked, Refusal) {
  use there <- result.try(store.has(new) |> result.map_error(NotStored))
  use <- bool.guard(there, Ok(There(new.file)))
  use used <- result.try(
    store.used(new.person_id) |> result.map_error(NotStored),
  )
  use <- bool.guard(used + new.file.bytes > domain.person_limit, Error(NoRoom))
  Ok(New(new))
}
