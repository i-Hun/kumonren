//// Keys with which programs ask one agent, for a person or for a team. A key acts
//// with what its principal may do at that moment, only in conversations of its
//// own, until it ends or somebody revokes it. Who may make and revoke keys, and
//// what a principal may use, is the question of the caller. So is the money:
//// `account` names the one that a key spends from.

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
import gleam/set.{type Set}
import gleam/string
import pog

/// Whose key it is. The key of a person ends with their access; the one of a
/// team depends on nobody.
pub type Owner {
  Person(id: String)
  Team(name: String)
}

/// What a program may ask. `team` is the name of the team whose agent it is,
/// none for the person's own; `agent` is one that people wrote, as `scope/name`.
/// A key of a team asks the agent of this team.
pub type Key {
  Key(
    id: String,
    owner: Owner,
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

/// Nobody can ask for `secret` again. Times are Unix seconds. `principal` is the
/// one of `principal`.
pub type Created {
  Created(id: String, principal: String, secret: String, expires_at: Int)
}

/// A key as people see it.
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
  Payer(key_id: String, owner: Owner, state: State)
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
  /// The owner has as many keys as they may.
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
  /// The owner sent more requests in a minute than `minute_limit`.
  TooFast
  AdmitTrouble(Trouble)
}

/// Requests of one owner in a minute, with all their keys together.
pub const minute_limit = domain.minute_limit

/// Keys of one owner that work at the same time.
pub const owner_limit = domain.owner_limit

/// Whether a token claims to be the secret of a key.
pub const is_secret = secret.is_secret

/// Makes a key in the transaction of the caller. A repeat gives the same key
/// with a new secret, and the one before it is worth nothing.
pub fn create(
  transaction: pog.Connection,
  owner owner: Owner,
  request_key request_key: String,
  name name: String,
  team team: Option(String),
  agent agent: Option(String),
  seconds seconds: Int,
) -> Result(Created, NotCreated) {
  let owner = owner_to_domain(owner)
  use store <- result.try(
    create_postgres.locked(transaction, owner)
    |> result.map_error(fn(error) { CreateTrouble(trouble(error)) }),
  )
  let new = secret.new()
  let key = domain.Key(id: secret.new_id(), owner:, name:, team:, agent:)
  let digest = secret.digest(new)
  create_key.handle(store, key, digest:, request_key:, seconds:)
  |> result.map(fn(stored) {
    // A repeat gives the id of the key that was there.
    let principal = domain.principal(domain.Key(..key, id: stored.id))
    let expires_at = stored.expires_at
    Created(id: stored.id, principal:, secret: new, expires_at:)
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
  database: pog.Connection,
  secret secret: String,
) -> Result(Key, NotAdmitted) {
  use shown <- result.try(
    admit_postgres.shown(database, secret.digest(secret))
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

/// A key and its state now. `None` when there is no such key.
pub fn find(
  database: pog.Connection,
  key_id key_id: String,
) -> Result(Option(#(Key, State)), Trouble) {
  read_postgres.key(database, key_id)
  |> result.map(
    option.map(_, fn(found) {
      let #(key, state) = found
      #(domain_key_to_public(key), domain_state_to_public(state))
    }),
  )
  |> result.map_error(trouble)
}

/// The keys of these owners that nobody revoked, the newest first.
pub fn of_owners(
  database: pog.Connection,
  owners owners: List(Owner),
) -> Result(List(Listed), Trouble) {
  read_postgres.of_owners(database, list.map(owners, owner_to_domain)) |> listed
}

/// The ids of every key that this owner ever had, also revoked ones.
pub fn ids_of_owner(
  database: pog.Connection,
  owner owner: Owner,
) -> Result(List(String), Trouble) {
  read_postgres.ids_of_owner(database, owner_to_domain(owner))
  |> result.map_error(trouble)
}

/// The keys of everybody that nobody revoked, the newest first.
pub fn of_everybody(database: pog.Connection) -> Result(List(Listed), Trouble) {
  read_postgres.of_everybody(database) |> listed
}

fn listed(
  found: Result(List(read_postgres.Listed), ports.StoreError),
) -> Result(List(Listed), Trouble) {
  use found <- result.map(result.map_error(found, trouble))
  use row <- list.map(found)
  Listed(
    key: domain_key_to_public(row.key),
    created_at: row.created_at,
    expires_at: row.expires_at,
    used_at: row.used_at,
    state: domain_state_to_public(row.state),
  )
}

/// Ends a key for good. A repeat changes nothing. `None` when there is no such
/// key.
pub fn revoke(
  database: pog.Connection,
  key_id key_id: String,
) -> Result(Option(RevokeOutcome), Trouble) {
  revoke_postgres.revoke(database, key_id)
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

/// Ends every key of an owner for good and gives the ids of those that were not
/// revoked before.
pub fn revoke_of(
  database: pog.Connection,
  owner owner: Owner,
) -> Result(List(String), Trouble) {
  revoke_postgres.revoke_of(database, owner_to_domain(owner))
  |> result.map_error(trouble)
}

/// Ends the keys of everybody and says how many. For a restore.
pub fn revoke_every(database: pog.Connection) -> Result(Int, Trouble) {
  revoke_postgres.revoke_every(database) |> result.map_error(trouble)
}

/// Who acts for a program, as the id of a person: the owner, or for a key of a
/// team somebody of its own, who is in no list of people.
pub fn principal(key: Key) -> String {
  domain.principal(key_to_domain(key))
}

/// A principal or a name that belongs to no key.
pub type NotOfKey =
  domain.NotOfKey

/// The id of the key behind a principal, an `Error` for a person.
pub const key_of_principal = domain.key_of_principal

/// The name that a conversation of a key has for people. No other key has it,
/// and they find the conversation by it.
pub fn conversation(key: Key, name: String) -> String {
  domain.conversation(key.id, name)
}

/// The name that the program of this key gave a conversation of it.
pub fn own_name(key_id: String, conversation: String) -> String {
  string.drop_start(
    conversation,
    string.length(domain.conversation(key_id, "")),
  )
}

/// The id of the key that this name of a conversation begins with. Anybody may
/// name a conversation so: it says nothing about whose it is.
pub const key_of_conversation = domain.key_of_conversation

/// Says that a conversation belongs to a key: the key pays for its turns, and
/// they stop when it ends.
pub fn keep_session(
  database: pog.Connection,
  session_id session_id: String,
  key_id key_id: String,
) -> Result(Nil, Trouble) {
  keep_postgres.keep(database, session_id, key_id) |> result.map_error(trouble)
}

/// The key of a conversation, `None` when it is one of a person.
pub fn payer(
  database: pog.Connection,
  session_id session_id: String,
) -> Result(Option(Payer), Trouble) {
  read_postgres.payer(database, session_id)
  |> result.map(
    option.map(_, fn(payer) {
      Payer(
        key_id: payer.key_id,
        owner: owner(payer.owner),
        state: domain_state_to_public(payer.state),
      )
    }),
  )
  |> result.map_error(trouble)
}

/// Hold a conversation's payer against revocation without waiting for a writer.
pub const try_hold_payer = read_postgres.try_hold_payer

/// Which of these conversations are paid by a key, even one that no longer works.
pub fn paid_sessions(
  database: pog.Connection,
  sessions: List(String),
) -> Result(Set(String), Trouble) {
  read_postgres.paid_sessions(database, sessions)
  |> result.map(set.from_list)
  |> result.map_error(trouble)
}

/// The account that the limit of a key is set for.
pub fn account(key_id: String) -> String {
  "key/" <> key_id
}

fn domain_key_to_public(key: domain.Key) -> Key {
  let domain.Key(id:, owner: whose, name:, team:, agent:) = key
  Key(id:, owner: owner(whose), name:, team:, agent:)
}

fn key_to_domain(key: Key) -> domain.Key {
  let Key(id:, owner:, name:, team:, agent:) = key
  domain.Key(id:, owner: owner_to_domain(owner), name:, team:, agent:)
}

fn owner(owner: domain.Owner) -> Owner {
  case owner {
    domain.Person(id:) -> Person(id:)
    domain.Team(name:) -> Team(name:)
  }
}

fn owner_to_domain(owner: Owner) -> domain.Owner {
  case owner {
    Person(id:) -> domain.Person(id:)
    Team(name:) -> domain.Team(name:)
  }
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
