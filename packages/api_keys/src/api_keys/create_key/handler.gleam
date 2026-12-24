//// Slice: make a key for a program. Whoever repeats a request never saw the
//// secret of the first answer, so the same key gets a new one, as long as no
//// program has used it.

import api_keys/domain.{type Invalid, type Key}
import api_keys/ports.{type Store, type StoreError, type Stored}
import gleam/bool
import gleam/option
import gleam/result

pub type Refusal {
  Rejected(Invalid)
  /// The person has as many keys as they may.
  TooMany
  RequestKeyReused
  NotStored(StoreError)
}

pub fn handle(
  store: Store,
  key: Key,
  digest digest: String,
  request_key request_key: String,
  seconds seconds: Int,
) -> Result(Stored, Refusal) {
  use new <- result.try(
    domain.new_key(key, digest:, request_key:, seconds:)
    |> result.map_error(Rejected),
  )
  use others <- result.try(store.others(new) |> result.map_error(NotStored))
  use <- bool.guard(others >= domain.person_limit, Error(TooMany))
  use stored <- result.try(store.add(new) |> result.map_error(NotStored))
  option.to_result(stored, RequestKeyReused)
}
