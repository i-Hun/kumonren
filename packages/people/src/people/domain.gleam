//// Rules of people and their browser sessions. Pure: no database, clock,
//// network or process. All ages are seconds by the clock of the database.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/string

/// The issuer of the one local user. A provider has an address instead.
pub const local_issuer = "local"

/// What the screen shows for the one local user.
pub const local_name = "Local user"

/// ADR-0022: a session ends after 30 minutes without a request of the person and
/// after ten hours, and the provider confirms the person every 15 minutes.
pub const idle_limit = 1800

/// Seconds that a session lives at most, however busy it is.
pub const age_limit = 36_000

/// Seconds that the word of the provider holds in a session.
pub const confirm_limit = 900

/// Without a browser nobody asks the provider, so its last word holds as long as
/// a session could have.
pub const vouched_limit = age_limit

/// ADR-0022: before work without a browser the provider is asked, unless it
/// vouched for the person within so many seconds.
pub const fresh_limit = 300

/// How long a request waits before it looks again whether another one has got the
/// answer of the provider, and how often.
pub const wait_ms = 500

pub const waits = 20

/// After a question about a person nobody asks again so soon. It is longer than
/// any call to the provider lasts.
pub const asking_pause = 60

/// While the provider is silent about somebody, nobody asks about anybody:
/// otherwise an outage would cost every person a whole timeout.
pub const silence_pause = 10

/// A sign-in at the provider has to come back within ten minutes.
pub const attempt_limit = 600

const name_limit = 200

/// Who enters a company without the approval of an administrator.
pub type Door {
  Everybody
  /// Nobody but the person whom the provider knows by this subject.
  ApprovedOnly(but: Option(String))
}

/// The decision at sign-in for somebody not already admitted.
pub type Admission {
  Admit
  RequireApproval
}

pub fn admission(door: Door, subject: String) -> Admission {
  case door {
    Everybody -> Admit
    ApprovedOnly(but: Some(first)) if first == subject -> Admit
    ApprovedOnly(..) -> RequireApproval
  }
}

/// How the installation stands to a person, whatever the provider says of them.
pub type Standing {
  /// They asked to come in, and no administrator has answered.
  Waiting
  Admitted
  ShutOut
}

/// Who decided about a person, as in the action log.
pub type Actor {
  Someone(id: String)
  Engine
  Installation
  Anonymous
}

/// `name` is only for the screen; `id` is what other modules keep.
pub type Person {
  Person(id: String, issuer: String, subject: String, name: String)
}

/// What an administrator asks to do with an account.
pub type Account {
  Enabled
  Disabled
}

/// A session as the database has it.
pub type Session {
  Session(
    person: Person,
    standing: Standing,
    age: Int,
    idle: Int,
    /// Since the provider confirmed the person.
    unconfirmed: Int,
    refresh_token: Option(BitArray),
  )
}

/// What a session is worth at this moment.
pub type Verdict {
  Good
  /// The provider has to confirm the person before the next answer.
  Unconfirmed(refresh_token: BitArray)
  Over
}

/// `issuer` is where people of this installation sign in now. A session from
/// before a change of it is over.
pub fn judge(session: Session, issuer: String) -> Verdict {
  let over =
    session.standing != Admitted
    || session.person.issuer != issuer
    || session.age >= age_limit
    || session.idle >= idle_limit
  use <- bool.guard(over, Over)
  use <- bool.guard(issuer == local_issuer, Good)
  case session.unconfirmed < confirm_limit, session.refresh_token {
    True, _ -> Good
    False, Some(token) -> Unconfirmed(token)
    // Nothing to ask the provider with: the person signs in again.
    False, None -> Over
  }
}

/// A person who can start or continue work without a browser.
pub fn is_active(
  person: Person,
  standing standing: Standing,
  vouched vouched: Option(Int),
) -> Bool {
  case standing, vouched {
    Waiting, _ | ShutOut, _ -> False
    Admitted, _ if person.issuer == local_issuer -> True
    Admitted, Some(age) -> age < vouched_limit
    Admitted, None -> False
  }
}

/// The name is only shown. PostgreSQL cannot store the zero character.
pub fn shown_name(name: String, subject: String) -> String {
  let clean = fn(text) {
    text
    |> string.replace("\u{0000}", "")
    |> string.trim
    |> string.slice(0, name_limit)
  }
  case clean(name) {
    "" -> clean(subject)
    name -> name
  }
}
