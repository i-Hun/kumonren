//// Slice: make a key for a program. Whoever repeats a request never saw the
//// secret of the first answer, so the same key gets a new one, as long as no
//// program has used it.

import api_keys/create_key/postgres
import api_keys/domain.{type Invalid, type Owner}
import api_keys/secret
import api_keys/store.{type StoreError}
import gleam/bool
import gleam/option.{type Option}
import gleam/result
import pog.{type Connection} as _

pub type Refusal {
  Rejected(Invalid)
  /// The owner has as many keys as they may.
  TooMany
  RequestKeyReused
  NotStored(StoreError)
}

pub type Created {
  Created(id: String, principal: String, secret: String, expires_at: Int)
}

pub fn handle(
  transaction: Connection,
  owner: Owner,
  request_key request_key: String,
  name name: String,
  team team: Option(String),
  agent agent: Option(String),
  seconds seconds: Int,
) -> Result(Created, Refusal) {
  use Nil <- result.try(
    postgres.lock_owner(transaction, owner) |> result.map_error(NotStored),
  )
  let token = secret.new()
  let key = domain.Key(id: secret.new_id(), owner:, name:, team:, agent:)
  use new <- result.try(
    domain.new_key(key, digest: secret.digest(token), request_key:, seconds:)
    |> result.map_error(Rejected),
  )
  use others <- result.try(
    postgres.count_others(transaction, new) |> result.map_error(NotStored),
  )
  use <- bool.guard(!domain.has_room(others), Error(TooMany))
  use stored <- result.try(
    postgres.add(transaction, new) |> result.map_error(NotStored),
  )
  use stored <- result.map(option.to_result(stored, RequestKeyReused))
  let postgres.Stored(id:, expires_at:) = stored
  // A repeat gives the id of the key that was there.
  let principal = domain.principal(domain.Key(..key, id:))
  Created(id:, principal:, secret: token, expires_at:)
}
