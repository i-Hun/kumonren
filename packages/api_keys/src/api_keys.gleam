//// Keys for scripts and services: of a person, or of a team. The only file
//// other packages import.
////
//// A key says who sends a request. It gives no rights: the caller asks
//// `people` whether the person is active and `rights` what the principal of
//// the key may use. Only the digest of a secret is kept.

import api_keys/adapters
import api_keys/check_key/handler as check_key
import api_keys/count_request/handler as count_request
import api_keys/create_key/handler as create_key
import api_keys/database
import api_keys/domain
import api_keys/list_keys/handler as list_keys
import api_keys/ports
import api_keys/revoke_key/handler as revoke_key
import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import pog

/// Every secret begins with this, so it is known for what it is wherever it
/// turns up.
pub const prefix = "kmk_"

pub const max_days = domain.max_days

pub type Store =
  ports.Store

pub type Owner {
  Person(id: String)
  Team(name: String)
}

pub type Access {
  /// Reading only.
  Read
  Write
}

pub type Key {
  Key(
    id: String,
    owner: Owner,
    name: String,
    access: Access,
    created_by: String,
    /// Seconds since 1970, like `expires_at`.
    created_at: Int,
    expires_at: Int,
    /// Neither revoked nor past its end date.
    live: Bool,
  )
}

/// A new key with its secret, which nobody can read again.
pub type Created {
  Created(key: Key, secret: String)
}

pub type Refusal {
  Invalid(field: String)
  /// No such key, or one that no longer works.
  NotFound
  /// The owner used up the requests of this minute; seconds until the next.
  TooMany(retry_after: Int)
  /// The outcome is unknown.
  TryAgain
  Failed(detail: String)
}

pub fn postgres(db: pog.Connection) -> Store {
  adapters.store(database.Own(db))
}

/// For a change that is one with a change of another module.
pub fn in_transaction(tx: pog.Connection) -> Store {
  adapters.store(database.Joined(tx))
}

/// The key ends `days` days from now.
pub fn create(
  store: Store,
  owner owner: Owner,
  name name: String,
  access access: Access,
  days days: Int,
  by by: String,
) -> Result(Created, Refusal) {
  let secret =
    prefix <> bit_array.base64_url_encode(crypto.strong_random_bytes(32), False)
  let id =
    crypto.strong_random_bytes(16)
    |> bit_array.base16_encode
    |> string.lowercase
  create_key.handle(
    store,
    ports.New(
      id:,
      digest: digest(secret),
      owner: owner_in(owner),
      name:,
      access: access_in(access),
      created_by: by,
      days:,
    ),
  )
  |> result.map(fn(key) { Created(key: key_out(key), secret:) })
  |> result.map_error(refusal)
}

/// The working key that has this secret.
pub fn authenticate(store: Store, secret: String) -> Result(Key, Refusal) {
  check_key.by_digest(store, digest(secret))
  |> result.map(key_out)
  |> result.map_error(refusal)
}

/// The working key with this id.
pub fn working(store: Store, id: String) -> Result(Key, Refusal) {
  check_key.by_id(store, id)
  |> result.map(key_out)
  |> result.map_error(refusal)
}

/// One more request of an owner, up to `per_minute` for all their keys.
pub fn count_request(
  store: Store,
  owner: Owner,
  per_minute: Int,
) -> Result(Nil, Refusal) {
  count_request.handle(store, owner_in(owner), per_minute)
  |> result.map_error(refusal)
}

/// Newest first, ended ones too; `None` for the keys of everybody. Checks no
/// right.
pub fn keys(store: Store, owner: Option(Owner)) -> Result(List(Key), Refusal) {
  list_keys.handle(store, option.map(owner, owner_in))
  |> result.map(list.map(_, key_out))
  |> result.map_error(refusal)
}

/// Ends a key at once and for good. A repeat succeeds. Checks no right.
pub fn revoke(
  store: Store,
  id id: String,
  by by: String,
) -> Result(Key, Refusal) {
  revoke_key.one(store, id, by)
  |> result.map(key_out)
  |> result.map_error(refusal)
}

/// Ends every key of an owner, with `None` every key there is. How many.
pub fn revoke_all(
  store: Store,
  owner: Option(Owner),
  by by: String,
) -> Result(Int, Refusal) {
  revoke_key.all(store, option.map(owner, owner_in), by)
  |> result.map_error(refusal)
}

/// Who acts when a request carries the key: the person, or for a team a
/// principal of its own.
pub fn principal(key: Key) -> String {
  case key.owner {
    Person(id:) -> id
    Team(..) -> domain.service_principal(key.id)
  }
}

/// The id of the key behind a principal; an `Error` for a person.
pub fn key_of_principal(person: String) -> Result(String, Nil) {
  domain.key_of_principal(person)
}

fn digest(secret: String) -> BitArray {
  crypto.hash(crypto.Sha256, bit_array.from_string(secret))
}

fn owner_in(owner: Owner) -> domain.Owner {
  case owner {
    Person(id:) -> domain.Person(id:)
    Team(name:) -> domain.Team(name:)
  }
}

fn owner_out(owner: domain.Owner) -> Owner {
  case owner {
    domain.Person(id:) -> Person(id:)
    domain.Team(name:) -> Team(name:)
  }
}

fn access_in(access: Access) -> domain.Access {
  case access {
    Read -> domain.Read
    Write -> domain.Write
  }
}

fn key_out(key: domain.Key) -> Key {
  Key(
    id: key.id,
    owner: owner_out(key.owner),
    name: key.name,
    access: case key.access {
      domain.Read -> Read
      domain.Write -> Write
    },
    created_by: key.created_by,
    created_at: key.created_at,
    expires_at: key.expires_at,
    live: key.live,
  )
}

fn refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.Refused(domain.Invalid(field:)) -> Invalid(field:)
    ports.Refused(domain.NotFound) -> NotFound
    ports.Refused(domain.TooMany(retry_after:)) -> TooMany(retry_after:)
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail:)
  }
}
