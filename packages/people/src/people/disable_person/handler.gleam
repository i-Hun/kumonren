//// Slice: shut a person out, or let them in, for the first time or again. Their
//// sessions end with it.

import gleam/bool
import gleam/result
import people/domain
import people/ports

pub type Refusal {
  UnknownPerson
  /// The one local user has nobody who could let them in again.
  LocalUser
  Store(ports.StoreError)
}

pub fn handle(
  store: ports.Store,
  person_id: String,
  disabled: Bool,
  by: domain.Actor,
) -> Result(Nil, Refusal) {
  use <- bool.guard(person_id == domain.local_issuer, Error(LocalUser))
  use found <- result.try(
    store.set_disabled(person_id, disabled, by) |> result.map_error(Store),
  )
  case found {
    True -> Ok(Nil)
    False -> Error(UnknownPerson)
  }
}
