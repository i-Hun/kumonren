//// Slice: shut a person out, or let them in, for the first time or again. Their
//// sessions end with it.

import gleam/bool
import gleam/result
import people/database
import people/domain
import people/ports
import people/session_store

/// Why nothing was changed.
pub type Refusal {
  UnknownPerson
  /// The one local user has nobody who could let them in again.
  LocalUser
  Store(ports.StoreError)
}

/// A repeat is no error. Letting a person in again brings back none of their
/// sessions.
pub fn handle(
  store: database.Scope,
  person_id: String,
  account: domain.Account,
  by: domain.Actor,
) -> Result(Nil, Refusal) {
  use <- bool.guard(person_id == domain.local_issuer, Error(LocalUser))
  use change <- result.try(
    session_store.set_account(store, person_id, account, by)
    |> result.map_error(Store),
  )
  case change {
    ports.AccountChanged | ports.AccountUnchanged -> Ok(Nil)
    ports.NoSuchPerson -> Error(UnknownPerson)
  }
}
