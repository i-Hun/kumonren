//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option}
import people/attempt.{type Attempt}
import people/domain.{type Person, type Session, type Standing}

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

pub type Store {
  Store(
    /// `False` when this sign-in came back before.
    use_attempt: fn(String) -> Result(Bool, StoreError),
    /// Writes the person and the session together. Only an admitted person gets a
    /// session; whoever has to wait is written all the same.
    start_session: fn(NewPerson, NewSession) -> Result(Start, StoreError),
    read_session: fn(String) -> Result(Option(Session), StoreError),
    /// `False` when another request asks the provider already.
    ask_provider: fn(String) -> Result(Bool, StoreError),
    /// The provider gave no answer: the next request may ask again.
    stop_asking: fn(String) -> Result(Nil, StoreError),
    /// `False` when the session ended meanwhile.
    confirm: fn(NewSession, String) -> Result(Bool, StoreError),
    /// The provider refused the person: ends the session and, when no other one
    /// is left, the person's right to work without a browser.
    refuse: fn(String) -> Result(Nil, StoreError),
    seen: fn(String) -> Result(Nil, StoreError),
    end_session: fn(String) -> Result(Nil, StoreError),
    /// Like `end_session`, when the person asked for it.
    sign_out: fn(String) -> Result(Nil, StoreError),
    /// `False` when there is no such person.
    /// Whoever is not disabled any more is admitted too.
    set_disabled: fn(String, Bool) -> Result(Bool, StoreError),
    read_person: fn(String) -> Result(Option(Known), StoreError),
    list_people: fn() -> Result(List(Known), StoreError),
  )
}

/// `id` is for a person who was never here before. `admitted` lets them in. False
/// takes nothing away from whoever was let in earlier.
pub type NewPerson {
  NewPerson(
    id: String,
    issuer: String,
    subject: String,
    name: String,
    admitted: Bool,
  )
}

pub type Start {
  Started(person: Person)
  Waiting
  ShutOut
}

/// A person without a session. `vouched` is the age of the last word of the
/// provider, and `None` after it refused them.
pub type Known {
  Known(person: Person, standing: Standing, vouched: Option(Int))
}

pub type Confirmed {
  Confirmed(subject: String, name: String, refresh_token: Option(String))
}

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
    sign_in_url: fn(Attempt) -> Result(String, ProviderError),
    exchange: fn(String, Attempt) -> Result(Confirmed, ProviderError),
    /// The refresh token and the subject it must still belong to.
    refresh: fn(String, String) -> Result(Confirmed, ProviderError),
  )
}
