//// The providers of sign-in that an administrator keeps in the web UI, beside
//// the one of the environment, and which provider vouches for whom. A person is
//// the pair of issuer and subject: nobody of one provider is ever somebody of
//// another one.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import people
import people/database
import people/ports
import people/provider
import people/sign_in_providers/postgres
import pog
import storage

pub type Stored =
  postgres.Stored

pub const stored = postgres.Stored

pub fn with_secret(stored: Stored, sealed_secret: BitArray) -> Stored {
  postgres.Stored(..stored, sealed_secret:)
}

pub const all = postgres.all

/// Adds a provider without a revision and changes that revision of one, but
/// never its issuer. Gives the new revision, or `None` when somebody else was
/// first or the issuer is taken.
pub fn save(
  database: pog.Connection,
  stored: Stored,
  revision revision: Option(Int),
) -> Result(Option(Int), storage.Failure) {
  postgres.save(database, stored, revision:)
}

pub const remove = postgres.remove

/// The names of those that were on, for a restored database. It signs nobody
/// out: `people.sign_everyone_out` does.
pub const switch_all_off = postgres.switch_all_off

/// Whether the secret was still the one of `before`.
pub fn replace_secret(
  database: pog.Connection,
  before before: Stored,
  sealed_secret sealed_secret: BitArray,
) -> Result(Bool, storage.Failure) {
  postgres.replace_secret(database, before, sealed_secret)
}

/// Whether the provider of this issuer is on. It stays so until the transaction
/// ends, so whoever turns it off also signs out who came in meanwhile.
pub const hold = postgres.hold

/// Signs out everybody of this issuer. Nobody vouches for them until they sign
/// in again. Call it in the transaction that turns the provider off.
pub const sign_out = postgres.sign_out

/// The name in an address and in the action log.
pub fn is_name(name: String) -> Bool {
  let letters = "abcdefghijklmnopqrstuvwxyz0123456789-"
  let length = string.length(name)
  use <- bool.guard(
    length == 0 || length > 40 || string.starts_with(name, "-"),
    False,
  )
  list.all(string.to_graphemes(name), string.contains(letters, _))
}

/// A provider that nobody supervises: its settings are loaded with the first
/// question and then kept.
pub fn provider(settings: people.Settings) -> people.Provider {
  provider.provider(
    worker: provider.OnDemand,
    issuer: settings.issuer,
    client_id: settings.client_id,
    client_secret: settings.client_secret,
    redirect_uri: settings.redirect_uri,
    scopes: settings.scopes,
    params: settings.params,
    required_claim: settings.required_claim,
    grant_secret: settings.grant_secret,
    seen: fn(_, _) { Ok(Nil) },
  )
}

/// The first provider together with others, which `find` gives by issuer when
/// they are on. Each person is asked about at their own.
pub fn with_others(
  first: people.Provider,
  find find: fn(String) -> Result(Option(people.Provider), storage.Failure),
) -> people.Provider {
  ports.Provider(..first, elsewhere: fn(issuer) {
    find(issuer) |> result.map_error(database.store_error)
  })
}

/// Who vouches for people of this issuer, `None` when nobody here does.
pub fn of_issuer(
  provider: people.Provider,
  issuer: String,
) -> Result(Option(people.Provider), people.Refusal) {
  ports.vouching(Some(provider), issuer)
  |> result.map(fn(found) {
    case found {
      Some(found) if found.issuer == issuer -> Some(found)
      Some(_) | None -> None
    }
  })
  |> result.map_error(fn(error) {
    case error {
      ports.StoreUnavailable -> people.TryAgain("database")
      ports.StoreDefect(detail:) -> people.Failed(detail:)
    }
  })
}

pub fn issuer(provider: people.Provider) -> String {
  provider.issuer
}
