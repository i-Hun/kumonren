//// Slice: keep a file of a conversation. A repeat of the same file changes
//// nothing and is allowed even when the person has no room left.

import files/domain.{type File, type Invalid}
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

pub fn handle(
  store: Store,
  session_id session_id: String,
  person_id person_id: String,
  turn_id turn_id: Option(String),
  name name: String,
  content content: BitArray,
) -> Result(File, Refusal) {
  use new <- result.try(
    domain.new_file(session_id:, person_id:, turn_id:, name:, content:)
    |> result.map_error(Rejected),
  )
  use there <- result.try(store.has(new) |> result.map_error(NotStored))
  use <- bool.guard(there, Ok(new.file))
  use used <- result.try(store.used(person_id) |> result.map_error(NotStored))
  use <- bool.guard(used + new.file.bytes > domain.person_limit, Error(NoRoom))
  store.add(new)
  |> result.replace(new.file)
  |> result.map_error(NotStored)
}
