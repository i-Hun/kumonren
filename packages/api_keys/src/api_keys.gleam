//// Keys with which programs of a person ask one agent of theirs. A key acts with
//// what its owner may do at that moment, only in conversations of its own, until
//// it ends or the owner revokes it. Whether the owner is still there and what
//// they may use is the question of the caller. So is the money: `account` names
//// the one that a key spends from.

import api_keys/admit_key/postgres as admit_postgres
import api_keys/create_key/handler as create_key
import api_keys/create_key/postgres as create_postgres
import api_keys/domain
import api_keys/keep_session/postgres as keep_postgres
import api_keys/ports
import api_keys/read_keys/postgres as read_postgres
import api_keys/revoke_key/postgres as revoke_postgres
import api_keys/secret
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import pog

/// What a program may ask. `team` is the name of the team whose agent it is,
/// none for the person's own; `agent` is one that people wrote, as `scope/name`.
pub type Key {
  Key(
    id: String,
    person_id: String,
    name: String,
    team: Option(String),
    agent: Option(String),
  )
}

pub type State {
  Works
  Expired
  Revoked
}

/// Nobody can ask for `secret` again. Times are Unix seconds.
pub type Created {
  Created(id: String, secret: String, expires_at: Int)
}

/// A key as its owner sees it.
pub type Listed {
  Listed(
    key: Key,
    created_at: Int,
    expires_at: Int,
    /// The last request, none before the first.
    used_at: Option(Int),
    state: State,
  )
}

/// The key that a conversation belongs to.
pub type Payer {
  Payer(key_id: String, state: State)
}

pub type RevokeOutcome {
  RevokedNow
  RevokedBefore
}

/// The database gave no answer, or a wrong one.
pub type Trouble {
  /// Not stored, or unknown. Safe to send again.
  TryAgain
  /// A defect. Sending again will not help.
  Failed(detail: String)
}

/// Why no key was made.
pub type NotCreated {
  InvalidName
  /// It is over at once or lasts longer than a year.
  InvalidPeriod
  /// The person has as many keys as they may.
  TooMany
  /// The same request made another key, or one that a program has used.
  RequestKeyReused
  CreateTrouble(Trouble)
}

/// Why a secret opens nothing.
pub type NotAdmitted {
  UnknownKey
  KeyExpired
  KeyRevoked
  /// More requests in a minute than `minute_limit`.
  TooFast
  AdmitTrouble(Trouble)
}

/// Requests of one key in a minute.
pub const minute_limit = domain.minute_limit

/// Keys of one person that work at the same time.
pub const person_limit = domain.person_limit

/// Whether a token claims to be the secret of a key.
pub const is_secret = secret.is_secret

/// Makes a key in the transaction of the caller. A repeat gives the same key
/// with a new secret, and the one before it is worth nothing.
pub fn create(
  tx: pog.Connection,
  person_id person_id: String,
  request_key request_key: String,
  name name: String,
  team team: Option(String),
  agent agent: Option(String),
  seconds seconds: Int,
) -> Result(Created, NotCreated) {
  use store <- result.try(
    create_postgres.locked(tx, person_id)
    |> result.map_error(fn(error) { CreateTrouble(trouble(error)) }),
  )
  let new = secret.new()
  let key = domain.Key(id: secret.new_id(), person_id:, name:, team:, agent:)
  let digest = secret.digest(new)
  create_key.handle(store, key, digest:, request_key:, seconds:)
  |> result.map(fn(stored) {
    Created(id: stored.id, secret: new, expires_at: stored.expires_at)
  })
  |> result.map_error(fn(refusal) {
    case refusal {
      create_key.Rejected(domain.InvalidName) -> InvalidName
      create_key.Rejected(domain.InvalidPeriod) -> InvalidPeriod
      create_key.TooMany -> TooMany
      create_key.RequestKeyReused -> RequestKeyReused
      create_key.NotStored(error) -> CreateTrouble(trouble(error))
    }
  })
}

/// The key of a request that shows this secret. The request is counted.
pub fn admit(
  db: pog.Connection,
  secret secret: String,
) -> Result(Key, NotAdmitted) {
  use shown <- result.try(
    admit_postgres.shown(db, secret.digest(secret))
    |> result.map_error(fn(error) { AdmitTrouble(trouble(error)) }),
  )
  use shown <- result.try(option.to_result(shown, UnknownKey))
  domain.judge(shown)
  |> result.map(domain_key_to_public)
  |> result.map_error(fn(turned) {
    case turned {
      domain.KeyExpired -> KeyExpired
      domain.KeyRevoked -> KeyRevoked
      domain.TooFast -> TooFast
    }
  })
}

/// The state of a key now, for an answer that stays open. `None` when there is
/// no such key.
pub fn state(
  db: pog.Connection,
  key_id key_id: String,
) -> Result(Option(State), Trouble) {
  read_postgres.state(db, key_id)
  |> result.map(option.map(_, domain_state_to_public))
  |> result.map_error(trouble)
}

/// The keys of a person that nobody revoked, the newest first.
pub fn of_person(
  db: pog.Connection,
  person_id person_id: String,
) -> Result(List(Listed), Trouble) {
  use found <- result.map(
    read_postgres.of_person(db, person_id) |> result.map_error(trouble),
  )
  use row <- list.map(found)
  Listed(
    key: domain_key_to_public(row.key),
    created_at: row.created_at,
    expires_at: row.expires_at,
    used_at: row.used_at,
    state: domain_state_to_public(row.state),
  )
}

/// Ends a key of this person for good. A repeat changes nothing. `None` when
/// they have no such key.
pub fn revoke(
  db: pog.Connection,
  person_id person_id: String,
  key_id key_id: String,
) -> Result(Option(RevokeOutcome), Trouble) {
  revoke_postgres.revoke(db, person_id, key_id)
  |> result.map(
    option.map(_, fn(revoked) {
      case revoked {
        revoke_postgres.RevokedNow -> RevokedNow
        revoke_postgres.RevokedBefore -> RevokedBefore
      }
    }),
  )
  |> result.map_error(trouble)
}

/// Ends the keys of everybody and says how many. For a restore; checks no right.
pub fn revoke_every(db: pog.Connection) -> Result(Int, Trouble) {
  revoke_postgres.revoke_every(db) |> result.map_error(trouble)
}

/// The name that a conversation of a key has for its owner. No other key has
/// it, and the owner finds the conversation by it.
pub fn conversation(key: Key, name: String) -> String {
  prefix(key.id) <> name
}

/// The name that the program of this key gave a conversation of it.
pub fn own_name(key_id: String, conversation: String) -> String {
  string.drop_start(conversation, string.length(prefix(key_id)))
}

fn prefix(key_id: String) -> String {
  "key-" <> key_id <> "-"
}

/// Says that a conversation belongs to a key: the key pays for its turns, and
/// they stop when it ends.
pub fn keep_session(
  db: pog.Connection,
  session_id session_id: String,
  key_id key_id: String,
) -> Result(Nil, Trouble) {
  keep_postgres.keep(db, session_id, key_id) |> result.map_error(trouble)
}

/// The key of a conversation, `None` when it is one of a person.
pub fn payer(
  db: pog.Connection,
  session_id session_id: String,
) -> Result(Option(Payer), Trouble) {
  read_postgres.payer(db, session_id)
  |> result.map(
    option.map(_, fn(payer) {
      Payer(key_id: payer.key_id, state: domain_state_to_public(payer.state))
    }),
  )
  |> result.map_error(trouble)
}

/// The account that the limit of a key is set for.
pub fn account(key_id: String) -> String {
  "key/" <> key_id
}

fn domain_key_to_public(key: domain.Key) -> Key {
  let domain.Key(id:, person_id:, name:, team:, agent:) = key
  Key(id:, person_id:, name:, team:, agent:)
}

fn domain_state_to_public(state: domain.State) -> State {
  case state {
    domain.Works -> Works
    domain.Expired -> Expired
    domain.Revoked -> Revoked
  }
}

fn trouble(error: ports.StoreError) -> Trouble {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}
