//// People, their preferences and browser sessions. A company signs in through
//// OpenID Connect; an installation without a provider has one local user.
//// This module says who somebody is, never what they may do.
////
//// Every request checks the session in the database. Turn tokens
//// are in `identity`. Other modules keep only `Person.id`.

import audit
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import people/actor as person_actor
import people/adapters
import people/ask_provider/handler as ask_provider
import people/attempt
import people/background
import people/check_person/handler as check_person
import people/check_session/handler as check_session
import people/disable_person/handler as disable_person
import people/domain
import people/expect_person/postgres as expected
import people/grants/postgres as grants
import people/language/postgres as languages
import people/list_people/handler as list_people
import people/ports
import people/provider
import people/refusal
import people/resume_session/handler as resume_session
import people/secret
import people/sign_everyone_out/postgres as sign_everyone_out_postgres
import people/sign_in_company/handler as sign_in_company
import people/sign_in_local/handler as sign_in_local
import people/sign_out/handler as sign_out
import pog

/// Seconds after which a browser may forget its cookies.
pub const session_seconds = domain.age_limit

/// Seconds within which a browser has to come back from the provider.
pub const attempt_seconds = domain.attempt_limit

/// `id` never changes or goes to somebody else; `issuer` and `subject` are what
/// the provider calls the person. The name is only for display and may change.
pub type Person {
  Person(id: String, issuer: String, subject: String, name: String)
}

pub type Language {
  English
  Russian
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

/// Why there is no answer about the person. `TryAgain` says nothing against
/// them; `Failed` is a defect for the log.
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

/// Its functions are for this module; other packages only pass it on.
pub type Store =
  ports.Store

/// Where people of a company sign in. Built by `provider` or `custom_provider`.
pub type Provider =
  ports.Provider

/// One try to sign in, tied to the browser that began it.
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
    /// More parameters of the request with which a person leaves for the
    /// provider. Google, for one, gives a refresh token only when asked with
    /// `access_type=offline`.
    params: List(#(String, String)),
    /// The name and value of a claim that the ID token of each person has to
    /// carry. A provider that signs in more than the people of the company tells
    /// them apart by it.
    required_claim: Option(#(String, String)),
    /// Seals the background grants. With another one they are lost.
    grant_secret: String,
  )
}

/// People and sessions in the database of the hub.
pub const postgres = adapters.postgres

/// The same store inside the open transaction of the caller, so that a person is
/// disabled and loses their rights at the same moment.
pub const in_transaction = adapters.in_transaction

/// Loads the settings and keys of the provider in the background. The hub starts
/// without them; until they come every sign-in gives `TryAgain`.
pub fn supervised(settings: Settings) -> ChildSpecification(Nil) {
  provider.supervised(settings.issuer)
}

/// The provider whose settings `supervised` loads. Start that first, with the
/// same `settings`.
pub fn provider(settings: Settings) -> Provider {
  observed_provider(settings, claim: "sub", seen: fn(_, _) { Ok(Nil) })
}

/// `seen` of `observed_provider` could not keep what it was told.
pub type Unrecorded {
  Unrecorded
}

/// Like `provider`, and `seen` gets the value of `claim` and the subject each
/// time the provider vouches for a person, before anything is written about
/// them. After an `Error` the person gets no answer and may try again. A person
/// whose ID token lacks the claim is not told to `seen`.
pub fn observed_provider(
  settings: Settings,
  claim claim: String,
  seen seen: fn(String, String) -> Result(Nil, Unrecorded),
) -> Provider {
  provider.provider(
    issuer: settings.issuer,
    client_id: settings.client_id,
    client_secret: settings.client_secret,
    redirect_uri: settings.redirect_uri,
    scopes: settings.scopes,
    params: settings.params,
    required_claim: settings.required_claim,
    grant_secret: settings.grant_secret,
    seen: fn(claims, subject) {
      case provider.directory_key(claims, claim, subject) {
        Some(value) ->
          seen(value, subject) |> result.replace_error(ports.Unrecorded)
        None -> Ok(Nil)
      }
    },
  )
}

/// What a provider says about a person.
pub type Confirmed {
  Confirmed(subject: String, name: String, refresh_token: Option(String))
}

/// A provider of another kind, and a stand-in for tests. `grant_url` gets `True`
/// when the person must be asked nothing, `exchange` the code and the attempt,
/// `refresh` the refresh token and the subject that it must belong to. Only
/// `ProviderRefused` says something about the person, and ends a session. After
/// `fresh_seconds` the hub asks before it starts work.
pub fn custom_provider(
  issuer issuer: String,
  fresh_seconds fresh_seconds: Int,
  grant_secret grant_secret: String,
  sign_in_url sign_in_url: fn(Attempt) -> Result(String, Refusal),
  grant_url grant_url: fn(Attempt, Bool) -> Result(String, Refusal),
  exchange exchange: fn(String, Attempt) -> Result(Confirmed, Refusal),
  refresh refresh: fn(String, String) -> Result(Confirmed, Refusal),
) -> Provider {
  provider.custom(
    issuer:,
    fresh_seconds:,
    grant_secret:,
    sign_in_url:,
    grant_url:,
    exchange:,
    refresh:,
    said: fn(confirmed) {
      let Confirmed(subject:, name:, refresh_token:) = confirmed
      ports.Confirmed(subject:, name:, refresh_token:)
    },
    failed: fn(refusal) {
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
    },
  )
}

/// The value that the provider sends back with the browser.
pub const attempt_state = attempt.state

/// Every sign-in needs a new one: it can be used once.
pub const new_attempt = attempt.new

/// For the cookie of the browser that signs in.
pub const attempt_to_text = attempt.to_text

/// The text is none that `attempt_to_text` gave.
pub type InvalidAttempt {
  InvalidAttempt
}

/// Reads the cookie of the browser. Whether the attempt is still open shows
/// only in `sign_in_company`.
pub fn attempt_from_text(text: String) -> Result(Attempt, InvalidAttempt) {
  attempt.from_text(text) |> result.replace_error(InvalidAttempt)
}

/// The page of the provider where this attempt goes on.
pub fn sign_in_url(
  provider: Provider,
  attempt: Attempt,
) -> Result(String, Refusal) {
  provider.sign_in_url(attempt) |> result.map_error(provider_refused)
}

/// What the `error` means that a provider sends back instead of a code.
pub fn returned_error(error: String) -> Refusal {
  provider.returned(error) |> provider_refused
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
  sign_in_company.handle(
    store,
    provider,
    secret,
    sign_in_company.Command(
      attempt:,
      state:,
      code:,
      person_id: secret.new_id(),
      door: door_to_domain(door),
    ),
  )
  |> result.map(signed_in(_, secret))
  |> result.map_error(fn(error) { refused(refusal.sign_in(error)) })
}

/// The caller has checked the token of the local user.
pub fn sign_in_local(store: Store) -> Result(SignedIn, Refusal) {
  let secret = secret.new()
  sign_in_local.handle(store, secret)
  |> result.map(signed_in(_, secret))
  |> result.map_error(store_refused)
}

/// Who sends a request with this cookie. `provider` is the one that people of
/// this installation use now, `None` for the local user. An `unattended`
/// request, one that the person did not cause, leaves the session as idle as it
/// was.
pub fn resume_session(
  store: Store,
  provider: Option(Provider),
  cookie cookie: String,
  unattended unattended: Bool,
) -> Result(Visit, Refusal) {
  use secret <- result.try(
    secret.from_text(cookie) |> result.replace_error(NotSignedIn),
  )
  let wait = fn() { process.sleep(domain.wait_ms) }
  let turns = domain.waits
  resume_session.handle(store, provider, secret, wait, turns, unattended:)
  |> result.map(fn(person) {
    Visit(domain_person_to_public(person), form_key: form_key(cookie))
  })
  |> result.map_error(fn(error) { refused(refusal.session(error)) })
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
  |> result.map_error(store_refused)
}

/// The `form_key` for a cookie. It does not say whether the session lives.
pub const form_key = secret.form_key

/// Ends the session of this browser. The person stays signed in at the provider.
pub fn sign_out(store: Store, cookie cookie: String) -> Result(Nil, Refusal) {
  case secret.from_text(cookie) {
    Ok(secret) ->
      sign_out.handle(store, secret) |> result.map_error(store_refused)
    Error(secret.NotASecret) -> Ok(Nil)
  }
}

/// Work for people whose browser is away. Its functions take the id of a person.
pub fn background(store: Store, provider: Option(Provider)) -> Background {
  use grant <- background.background(store, provider, refused, started)
  case grant {
    ports.Given -> Given
    ports.Withdrawn -> Withdrawn
    ports.Absent -> Absent
  }
}

/// `background` tells what each function does.
pub type Background =
  background.Background(Start, Grant, Refusal)

/// Whether new work may start. Only `MayStart` is a yes.
pub type Start {
  MayStart
  /// Somebody else asks the provider at this moment: ask again soon.
  AskAgain
  /// The provider is silent.
  NoAnswer(detail: String)
}

fn started(start: ask_provider.Start) -> Start {
  case start {
    ask_provider.MayStart -> MayStart
    ask_provider.AskAgain -> AskAgain
    ask_provider.NoAnswer(detail:) -> NoAnswer(detail:)
  }
}

/// Whether the hub may ask the provider about a person who is away.
pub type Grant {
  Given
  /// The person took it back, and a sign-in must not bring it again.
  Withdrawn
  /// Never given, or lost at the provider.
  Absent
}

/// `may_go_on` without a question to the provider, for a transaction. An unknown,
/// waiting or disabled person is a no. A person of a company needs the word of the
/// provider from the last ten hours, and a refusal of the provider takes it away.
/// An error is not a yes: ask again, and do nothing until then.
pub fn is_active(
  store: Store,
  person_id person_id: String,
) -> Result(Bool, Refusal) {
  check_person.handle(store, person_id) |> result.map_error(store_refused)
}

/// For issuing a credential. Hold the person against disable through commit,
/// and check their current standing only after acquiring the lock.
pub fn lock_active(
  transaction: pog.Connection,
  person_id person_id: String,
) -> Result(Bool, Refusal) {
  case grants.lock_person(transaction, person_id) {
    Ok(True) -> is_active(in_transaction(transaction), person_id:)
    Ok(False) -> Ok(False)
    Error(reason) -> Error(store_refused(reason))
  }
}

/// Only an explicit choice counts, never a browser default.
pub fn language(
  database: pog.Connection,
  person_id: String,
) -> Result(Option(String), Refusal) {
  languages.read(database, person_id) |> result.map_error(store_refused)
}

pub fn set_language(
  database: pog.Connection,
  person_id: String,
  language: Language,
) -> Result(Nil, Refusal) {
  let code = case language {
    English -> "en"
    Russian -> "ru"
  }
  case languages.save(database, person_id, code) {
    Ok(True) -> Ok(Nil)
    Ok(False) -> Error(UnknownPerson)
    Error(error) -> Error(store_refused(error))
  }
}

/// Somebody who signed in at least once, whether or not they may still work.
pub fn find_person(
  store: Store,
  person_id person_id: String,
) -> Result(Person, Refusal) {
  case store.read_person(person_id) {
    Ok(Some(known)) -> Ok(domain_person_to_public(known.person))
    Ok(None) -> Error(UnknownPerson)
    Error(error) -> Error(store_refused(error))
  }
}

/// Somebody who signed in or asked to. `created_at` is their first sign-in, so
/// also when they asked to come in.
pub type Listed {
  Listed(person: Person, status: Status, created_at: Timestamp)
}

/// Whether the person may work now, for a list on the screen.
pub type Status {
  /// They asked to come in, and no administrator has answered.
  Waiting
  /// `is_active` says yes.
  Active
  /// The person has to sign in first.
  MustSignIn
  Disabled
}

/// Everybody, by name. For the installation itself: this checks no right.
pub fn everybody(store: Store) -> Result(List(Listed), Refusal) {
  list_people.handle(store)
  |> result.map(
    list.map(_, fn(listed) {
      let list_people.Listed(person:, status:, created_at:) = listed
      let status = handler_status_to_public(status)
      Listed(person: domain_person_to_public(person), status:, created_at:)
    }),
  )
  |> result.map_error(store_refused)
}

/// How the installation stands to a person, whatever the provider says of them.
pub type Admission {
  Waits
  LetIn
  ShutOut
}

/// A person whom a company directory names.
pub type Expected {
  Expected(person_id: String, admission: Admission)
}

/// The person of this subject, written and let in when they were never here, so
/// that a directory can give them roles or keep them out before they sign in.
/// For the installation itself: this checks no right.
pub fn expect(
  database: pog.Connection,
  issuer issuer: String,
  subject subject: String,
  name name: String,
) -> Result(Expected, Refusal) {
  let shown = domain.shown_name(name, subject)
  expected.expect(database, secret.new_id(), issuer, subject, shown)
  |> result.map(fn(found) {
    let #(person_id, disabled, admitted) = found
    let admission = case disabled, admitted {
      True, _ -> ShutOut
      False, True -> LetIn
      False, False -> Waits
    }
    Expected(person_id:, admission:)
  })
  |> result.map_error(store_refused)
}

/// Shuts a person out: their sessions end now, and the provider cannot sign them
/// in. `by` is who the action log names. A repeat changes and records nothing.
pub fn disable(
  store: Store,
  person_id person_id: String,
  by by: audit.Actor,
) -> Result(Nil, Refusal) {
  let actor = person_actor.from_audit(by)
  disable_person.handle(store, person_id, domain.Disabled, actor)
  |> result.map_error(fn(error) { refused(refusal.disable(error)) })
}

/// Lets a person sign in, for the first time or again. It brings back no session,
/// and a repeat changes and records nothing.
pub fn enable(
  store: Store,
  person_id person_id: String,
  by by: audit.Actor,
) -> Result(Nil, Refusal) {
  let actor = person_actor.from_audit(by)
  disable_person.handle(store, person_id, domain.Enabled, actor)
  |> result.map_error(fn(error) { refused(refusal.disable(error)) })
}

/// What `sign_everyone_out` ended.
pub type SignedOut {
  SignedOut(sessions: Int, people: Int)
}

/// Signs out everybody but the local user. For a restore; checks no right.
pub fn sign_everyone_out(
  database: pog.Connection,
) -> Result(SignedOut, Refusal) {
  sign_everyone_out_postgres.sign_out(database)
  |> result.map(fn(counts) { SignedOut(sessions: counts.0, people: counts.1) })
  |> result.map_error(store_refused)
}

fn signed_in(person: domain.Person, secret: secret.Secret) -> SignedIn {
  SignedIn(domain_person_to_public(person), secret.to_text(secret))
}

fn domain_person_to_public(person: domain.Person) -> Person {
  let domain.Person(id:, issuer:, subject:, name:) = person
  Person(id:, issuer:, subject:, name:)
}

fn door_to_domain(door: Door) -> domain.Door {
  case door {
    Everybody(..) -> domain.Everybody
    ApprovedOnly(first_administrator:) ->
      domain.ApprovedOnly(but: first_administrator)
  }
}

fn handler_status_to_public(status: list_people.Status) -> Status {
  case status {
    list_people.Waiting -> Waiting
    list_people.Active -> Active
    list_people.MustSignIn -> MustSignIn
    list_people.Disabled -> Disabled
  }
}

fn provider_refused(error: ports.ProviderError) -> Refusal {
  refused(refusal.provider(error))
}

fn store_refused(error: ports.StoreError) -> Refusal {
  refused(refusal.store(error))
}

fn refused(refusal: refusal.Refusal) -> Refusal {
  case refusal {
    refusal.NotSignedIn -> NotSignedIn
    refusal.AttemptRefused -> AttemptRefused
    refusal.ProviderRefused(detail:) -> ProviderRefused(detail:)
    refusal.PersonDisabled -> PersonDisabled
    refusal.AwaitingApproval -> AwaitingApproval
    refusal.UnknownPerson -> UnknownPerson
    refusal.LocalUser -> LocalUser
    refusal.TryAgain(detail:) -> TryAgain(detail:)
    refusal.Failed(detail:) -> Failed(detail:)
  }
}
