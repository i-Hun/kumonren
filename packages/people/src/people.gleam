//// Public entry of the module. Other packages import only this file.
////
//// People, how they sign in and the sessions of their browsers. A person of a
//// company signs in at the provider of the company through OpenID Connect; an
//// installation without a provider has one local user. This module says who
//// somebody is, never what they may do.
////
//// Other modules keep `Person.id` and nothing else: the hub made it, and it never
//// changes or goes to someone else.
////
//// A session lives in the database, and each request asks it again. It ends after
//// 30 minutes without a request and after ten hours. Every 15 minutes the
//// provider has to confirm the person (ADR-0022). Turn tokens are in `identity`.

import audit
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option}
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import people/actor
import people/attempt
import people/check_person/handler as check_person
import people/check_session/handler as check_session
import people/disable_person/handler as disable_person
import people/domain
import people/list_people/handler as list_people
import people/ports
import people/provider
import people/resume_session/handler as resume_session
import people/secret
import people/sign_everyone_out/postgres as sign_everyone_out_postgres
import people/sign_in_company/handler as sign_in_company
import people/sign_in_local/handler as sign_in_local
import people/sign_out/handler as sign_out
import people/store/postgres
import pog

/// Seconds after which a browser may forget its cookies.
pub const session_seconds = domain.age_limit

pub const attempt_seconds = domain.attempt_limit

pub type Person {
  Person(
    id: String,
    issuer: String,
    subject: String,
    /// For the screen only: people choose it and change it.
    name: String,
  )
}

/// Whoever has the token of the local user.
pub const local_user =
  Person(
    id: domain.local_issuer,
    issuer: domain.local_issuer,
    subject: domain.local_issuer,
    name: domain.local_name,
  )

/// `cookie` is the secret of the session. Nobody but the browser gets it.
pub type SignedIn {
  SignedIn(person: Person, cookie: String)
}

/// Who sends a request. A form of this browser carries `form_key`, and a page of
/// another site cannot know it.
pub type Visit {
  Visit(person: Person, form_key: String)
}

pub type Refusal {
  NotSignedIn
  /// The sign-in was begun in another browser, or it was used already.
  AttemptRefused
  /// The provider said no, or its answer did not pass a check.
  ProviderRefused(detail: String)
  PersonDisabled
  /// Their request is kept, and an administrator has not let them in yet.
  AwaitingApproval
  UnknownPerson
  /// The local user cannot be disabled.
  LocalUser
  /// The provider or the database gave no answer.
  TryAgain(detail: String)
  Failed(detail: String)
}

pub type Store =
  ports.Store

pub type Provider =
  ports.Provider

pub type Attempt =
  attempt.Attempt

/// One client of an OpenID Connect provider. `scopes` are added to `openid` and
/// `profile`: some providers give a refresh token only for `offline_access`.
pub type Settings {
  Settings(
    issuer: String,
    client_id: String,
    client_secret: String,
    redirect_uri: String,
    scopes: List(String),
  )
}

pub fn postgres(db: pog.Connection) -> Store {
  postgres.postgres(db)
}

/// The same store inside the open transaction of the caller, so that a person is
/// disabled and loses their rights at the same moment.
pub fn in_transaction(tx: pog.Connection) -> Store {
  postgres.in_transaction(tx)
}

/// Loads the settings and keys of the provider in the background. The hub starts
/// without them; until they come every sign-in gives `TryAgain`.
pub fn supervised(settings: Settings) -> ChildSpecification(Nil) {
  provider.supervised(to_settings(settings))
}

pub fn provider(settings: Settings) -> Provider {
  provider.provider(to_settings(settings))
}

/// What a provider says about a person.
pub type Confirmed {
  Confirmed(subject: String, name: String, refresh_token: Option(String))
}

/// A provider of another kind, and a stand-in for tests. `exchange` gets the code
/// and the attempt, `refresh` the refresh token and the subject that it must
/// belong to. `ProviderRefused` ends a session; any other refusal says nothing
/// about the person.
pub fn custom_provider(
  issuer issuer: String,
  sign_in_url sign_in_url: fn(Attempt) -> Result(String, Refusal),
  exchange exchange: fn(String, Attempt) -> Result(Confirmed, Refusal),
  refresh refresh: fn(String, String) -> Result(Confirmed, Refusal),
) -> Provider {
  let said = fn(refusal) {
    case refusal {
      ProviderRefused(detail:) -> ports.Denied(detail:)
      NotSignedIn
      | AttemptRefused
      | PersonDisabled
      | AwaitingApproval
      | UnknownPerson
      | LocalUser
      | TryAgain(..)
      | Failed(..) -> ports.Unanswered(string.inspect(refusal))
    }
  }
  let word = fn(confirmed: Confirmed) {
    ports.Confirmed(confirmed.subject, confirmed.name, confirmed.refresh_token)
  }
  provider.custom(issuer, sign_in_url, exchange, refresh, word, said)
}

/// The value that the provider sends back with the browser.
pub const attempt_state = attempt.state

pub const new_attempt = attempt.new

/// For the cookie of the browser that signs in.
pub const attempt_to_text = attempt.to_text

pub const attempt_from_text = attempt.from_text

/// The page of the provider where this attempt goes on.
pub fn sign_in_url(
  provider: Provider,
  attempt: Attempt,
) -> Result(String, Refusal) {
  provider.sign_in_url(attempt) |> result.map_error(provider_refusal)
}

/// What the `error` means that a provider sends back instead of a code.
pub fn returned_error(error: String) -> Refusal {
  provider.returned(error) |> provider_refusal
}

/// Who enters without the approval of an administrator: everybody whom the
/// provider knows, or only whom it knows by the subject `first_administrator`.
pub type Door {
  Everybody(first_administrator: Option(String))
  ApprovedOnly(first_administrator: Option(String))
}

/// `state` and `code` are what the browser brought back. Whoever may not enter
/// yet leaves a request; whoever was let in once needs no approval again.
pub fn sign_in_company(
  store: Store,
  provider: Provider,
  door door: Door,
  attempt attempt: Attempt,
  state state: String,
  code code: String,
) -> Result(SignedIn, Refusal) {
  let secret = secret.new()
  let door = case door {
    Everybody(..) -> domain.Everybody
    ApprovedOnly(first_administrator:) ->
      domain.ApprovedOnly(first_administrator)
  }
  let person_id = secret.new_id()
  sign_in_company.Command(attempt:, state:, code:, person_id:, door:)
  |> sign_in_company.handle(store, provider, secret, _)
  |> result.map(signed_in(_, secret))
  |> result.map_error(fn(refusal) {
    case refusal {
      sign_in_company.NotYours -> AttemptRefused
      sign_in_company.Disabled -> PersonDisabled
      sign_in_company.AwaitingApproval -> AwaitingApproval
      sign_in_company.Provider(error) -> provider_refusal(error)
      sign_in_company.Store(error) -> store_refusal(error)
    }
  })
}

/// The caller has checked the token of the local user.
pub fn sign_in_local(store: Store) -> Result(SignedIn, Refusal) {
  let secret = secret.new()
  sign_in_local.handle(store, secret)
  |> result.map(signed_in(_, secret))
  |> result.map_error(store_refusal)
}

const wait_ms = 500

const waits = 20

/// Who sends a request with this cookie. `provider` is the one that people of
/// this installation use now, `None` for the local user.
pub fn resume_session(
  store: Store,
  provider: Option(Provider),
  cookie cookie: String,
) -> Result(Visit, Refusal) {
  use secret <- result.try(
    secret.from_text(cookie) |> result.replace_error(NotSignedIn),
  )
  let wait = fn() { process.sleep(wait_ms) }
  resume_session.handle(store, provider, secret, wait, waits)
  |> result.map(fn(person) { Visit(to_public(person), form_key(cookie)) })
  |> result.map_error(fn(refusal) {
    case refusal {
      resume_session.NotSignedIn -> NotSignedIn
      resume_session.TryAgain(detail:) -> TryAgain(detail:)
      resume_session.Broken(detail:) -> Failed(detail:)
    }
  })
}

/// Does the session hold: for an open answer. Asking keeps no session alive.
pub fn session_holds(
  store: Store,
  provider: Option(Provider),
  cookie cookie: String,
) -> Result(Bool, Refusal) {
  secret.from_text(cookie)
  |> result.map(check_session.handle(store, provider, _))
  |> result.unwrap(Ok(False))
  |> result.map_error(store_refusal)
}

/// The `form_key` of the session with this cookie. It says nothing about whether
/// the session lives.
pub const form_key = secret.form_key

/// Ends the session of this browser. The person stays signed in at the provider.
pub fn sign_out(store: Store, cookie cookie: String) -> Result(Nil, Refusal) {
  case secret.from_text(cookie) {
    Ok(secret) ->
      sign_out.handle(store, secret) |> result.map_error(store_refusal)
    Error(Nil) -> Ok(Nil)
  }
}

/// May work without a browser go on for this person: a turn, an approval, a tool
/// call. An unknown, waiting or disabled person is a no. A person of a company
/// needs the word of the provider from the last ten hours, and a refusal of the
/// provider takes it away. An error is not a yes: ask again, do nothing until then.
pub fn is_active(
  store: Store,
  person_id person_id: String,
) -> Result(Bool, Refusal) {
  check_person.handle(store, person_id) |> result.map_error(store_refusal)
}

pub type Standing {
  /// They asked to come in, and no administrator has answered.
  Waiting
  Admitted
  ShutOut
}

/// Somebody who signed in or asked to. `active` is the answer of `is_active`,
/// `created_at` their first sign-in, so also when they asked to come in.
pub type Listed {
  Listed(
    person: Person,
    standing: Standing,
    active: Bool,
    created_at: Timestamp,
  )
}

/// Everybody, by name. For the installation itself: this checks no right.
pub fn everybody(store: Store) -> Result(List(Listed), Refusal) {
  list_people.handle(store)
  |> result.map(
    list.map(_, fn(listed) {
      let list_people.Listed(person:, standing:, active:, created_at:) = listed
      let standing = case standing {
        domain.Waiting -> Waiting
        domain.Admitted -> Admitted
        domain.ShutOut -> ShutOut
      }
      Listed(person: to_public(person), standing:, active:, created_at:)
    }),
  )
  |> result.map_error(store_refusal)
}

/// Shuts a person out: their sessions end now, and the provider cannot sign them
/// in. `by` is who the action log names. A repeat changes and records nothing.
pub fn disable(
  store: Store,
  person_id person_id: String,
  by by: audit.Actor,
) -> Result(Nil, Refusal) {
  change(store, person_id, True, by)
}

/// Lets a person sign in, for the first time or again. It brings back no session,
/// and a repeat changes and records nothing.
pub fn enable(
  store: Store,
  person_id person_id: String,
  by by: audit.Actor,
) -> Result(Nil, Refusal) {
  change(store, person_id, False, by)
}

fn change(
  store: Store,
  person_id: String,
  disabled: Bool,
  by: audit.Actor,
) -> Result(Nil, Refusal) {
  disable_person.handle(store, person_id, disabled, actor.from_audit(by))
  |> result.map_error(fn(refusal) {
    case refusal {
      disable_person.UnknownPerson -> UnknownPerson
      disable_person.LocalUser -> LocalUser
      disable_person.Store(error) -> store_refusal(error)
    }
  })
}

/// Signs out everybody but the local user, and says how many `sessions` ended and
/// how many `people` have to sign in again. For a restore; checks no right.
pub const sign_everyone_out = sign_everyone_out_postgres.sign_out

fn signed_in(person: domain.Person, secret: secret.Secret) -> SignedIn {
  SignedIn(person: to_public(person), cookie: secret.to_text(secret))
}

fn to_public(person: domain.Person) -> Person {
  Person(person.id, person.issuer, person.subject, person.name)
}

fn to_settings(settings: Settings) -> provider.Settings {
  let Settings(issuer:, client_id:, client_secret:, redirect_uri:, scopes:) =
    settings
  provider.Settings(issuer:, client_id:, client_secret:, redirect_uri:, scopes:)
}

fn provider_refusal(error: ports.ProviderError) -> Refusal {
  case error {
    ports.Denied(detail:) | ports.Untrusted(detail:) -> ProviderRefused(detail:)
    ports.Unanswered(detail:) -> TryAgain("provider: " <> detail)
  }
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain("database")
    ports.StoreDefect(detail:) -> Failed(detail:)
  }
}
