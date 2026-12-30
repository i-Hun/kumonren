//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option, None, Some}
import gleam/time/timestamp.{type Timestamp}
import people/attempt.{type Attempt}
import people/domain.{
  type Account, type Actor, type Admission, type Person, type Session,
  type Standing,
}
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

/// Sessions and attempts are found by a digest. No secret of a browser reaches
/// the store.
pub type Store {
  Store(
    /// Spends the attempt of a sign-in that came back.
    use_attempt: fn(String) -> Result(Return, StoreError),
    /// Reaps old sessions before the sign-in transaction takes a person lock.
    forget_expired_sessions: fn() -> Result(Nil, StoreError),
    /// Writes the person and the session together. Only an admitted person gets a
    /// session; whoever has to wait is written all the same.
    start_session: fn(NewPerson, NewSession) -> Result(Start, StoreError),
    read_session: fn(String) -> Result(Option(Session), StoreError),
    /// Only one request at a time asks the provider.
    ask_provider: fn(String) -> Result(Asker, StoreError),
    /// The provider gave no answer: the next request may ask again.
    stop_asking: fn(String) -> Result(Nil, StoreError),
    /// The provider confirmed the person, who has this name now.
    confirm: fn(NewSession, String, Bool) -> Result(Confirmation, StoreError),
    /// The provider refused the person: ends the session and, when no other one
    /// is left, the person's right to work without a browser.
    refuse: fn(String) -> Result(Nil, StoreError),
    seen: fn(String) -> Result(Nil, StoreError),
    end_session: fn(String) -> Result(Nil, StoreError),
    /// Like `end_session`, when the person asked for it.
    sign_out: fn(String) -> Result(Nil, StoreError),
    /// Enabling an account admits the person too. A repeat writes nothing.
    set_account: fn(String, Account, Actor) -> Result(AccountChange, StoreError),
    read_person: fn(String) -> Result(Option(Known), StoreError),
    list_people: fn() -> Result(List(Known), StoreError),
    grants: Grants,
  )
}

/// What lets the hub ask the provider about a person whose browser is away.
pub type Grant {
  Given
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

/// The background grants, by person. Sealed bytes go in and come out.
pub type Grants {
  Grants(
    read: fn(String) -> Result(Grant, StoreError),
    /// The grant that is valid now, and with it the turn to ask the provider,
    /// unless its word is younger than these seconds.
    take_turn: fn(String, Int) -> Result(Turn, StoreError),
    /// The provider said yes: its word is fresh and this grant is the next one.
    /// Counts for nothing without the turn or for a waiting or disabled person.
    renew: fn(String, BitArray) -> Result(Nil, StoreError),
    /// The provider said no to this grant: it is gone with every older word, and
    /// each open browser that rests on one has to ask for itself. Nothing when the
    /// person has another grant now.
    refuse: fn(String, BitArray) -> Result(Nil, StoreError),
    /// It gave no answer. The turn stays taken for a while.
    silent: fn(String) -> Result(Nil, StoreError),
    /// Nothing can open this grant.
    lose: fn(String, BitArray) -> Result(Nil, StoreError),
    give: fn(String, BitArray) -> Result(Giving, StoreError),
    withdraw: fn(String) -> Result(Withdrawal, StoreError),
    /// Forgets that the person withdrew it.
    allow: fn(String) -> Result(Nil, StoreError),
  )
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

/// Only `Denied` says something about the person.
pub type ProviderError {
  /// The provider said no.
  Denied(detail: String)
  /// Its answer did not pass a check.
  Untrusted(detail: String)
  /// It gave no answer.
  Unanswered(detail: String)
}

/// The provider where the people of a company sign in.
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
  )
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
