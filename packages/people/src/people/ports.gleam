//// The OpenID Connect provider seam and values exchanged with persistence.

import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import people/attempt.{type Attempt}
import people/domain.{type Admission, type Person, type Standing}
import people/vault.{type Vault}

/// Why the store did not do a step.
pub type StoreError {
  /// Not stored, or unknown.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// `id` is the digest of the cookie.
pub type NewSession {
  NewSession(id: String, refresh_token: Option(BitArray))
}

/// Whether a sign-in came back for the first time.
pub type Return {
  FirstReturn
  RepeatedReturn
}

/// Which request asks the provider about a session.
pub type Asker {
  ThisRequest
  AnotherRequest
}

/// What became of the word of the provider for a session.
pub type Confirmation {
  Kept
  /// The session ended meanwhile: nothing was written.
  SessionGone
}

/// Whether an account could be changed.
pub type AccountChange {
  AccountChanged
  AccountUnchanged
  NoSuchPerson
}

/// What lets the hub ask the provider about a person whose browser is away.
pub type Grant {
  Given(sealed: BitArray)
  /// The person took it back, and a sign-in must not bring it again.
  Withdrawn
  /// Never given, or lost at the provider.
  Absent
}

/// Who asks the provider about a person.
pub type Turn {
  /// This caller, with the sealed grant.
  Taken(sealed: BitArray)
  /// Somebody else at this moment, or they have just got an answer.
  Busy
  /// Nobody for a while: the provider gave no answer to the last question.
  Paused
}

/// `id` is for a person who was never here before. Requiring approval takes
/// nothing away from whoever was let in earlier.
pub type NewPerson {
  NewPerson(
    id: String,
    issuer: String,
    subject: String,
    name: String,
    admission: Admission,
  )
}

pub type Start {
  Started(person: Person)
  Waiting
  ShutOut
}

/// A person without a session. `vouched` is the age of the last word of the
/// provider, and `None` after it refused them. `created_at` is their first
/// sign-in, so also when they asked to come in.
pub type Known {
  Known(
    person: Person,
    standing: Standing,
    vouched: Option(Int),
    created_at: Timestamp,
  )
}

/// What the provider says after a sign-in or a refresh. `name` may be empty.
pub type Confirmed {
  Confirmed(
    subject: String,
    name: String,
    verified_email: Option(String),
    refresh_token: Option(String),
  )
}

/// Only `Denied` says something against the person.
pub type ProviderError {
  /// The provider said no.
  Denied(detail: String)
  /// Its answer did not pass a check.
  Untrusted(detail: String)
  /// It gave no answer.
  Unanswered(detail: String)
  /// It confirmed the person, and the hub could not do what follows from that.
  /// The old refresh token may be spent, so the new one has to be kept.
  Unrecorded(refresh_token: Option(String))
}

/// The detail of `Unrecorded`.
pub const unrecorded = "sign-in not recorded"

/// A provider where the people of a company sign in.
pub type Provider {
  Provider(
    issuer: String,
    /// How long its word about a person is enough to start work without asking.
    fresh_seconds: Int,
    /// Seals the background grants.
    vault: Vault,
    sign_in_url: fn(Attempt) -> Result(String, ProviderError),
    /// Like `sign_in_url`, for a refresh token that should outlive the session of
    /// the person there. `True`: the provider must ask them nothing.
    grant_url: fn(Attempt, Bool) -> Result(String, ProviderError),
    exchange: fn(String, Attempt) -> Result(Confirmed, ProviderError),
    /// The refresh token and the subject it must still belong to.
    refresh: fn(String, String) -> Result(Confirmed, ProviderError),
    /// Another provider of the installation, by its issuer, while it is on.
    elsewhere: fn(String) -> Result(Option(Provider), StoreError),
  )
}

/// The provider of people of this issuer, or the first one, which does not
/// vouch for them, when nobody here does.
pub fn vouching(
  provider: Option(Provider),
  issuer: String,
) -> Result(Option(Provider), StoreError) {
  case provider {
    Some(first) if first.issuer != issuer ->
      first.elsewhere(issuer) |> result.map(option.or(_, provider))
    Some(_) | None -> Ok(provider)
  }
}

/// Where people of this installation sign in now. Without a provider that is
/// the hub itself, for the local user.
pub fn issuer(provider: Option(Provider)) -> String {
  case provider {
    Some(provider) -> provider.issuer
    None -> domain.local_issuer
  }
}

/// What became of a new grant.
pub type Giving {
  GrantKept
  /// The person waits, is disabled or has withdrawn it.
  GrantBarred
}

/// What became of taking the grant of a person back.
pub type Withdrawal {
  GrantWithdrawn
  PersonNotFound
}
