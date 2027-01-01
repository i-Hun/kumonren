//// People, their preferences and browser sessions. A company signs in through
//// OpenID Connect; an installation without a provider has one local user.
//// Each request checks the session; permissions and turn tokens live elsewhere.

import audit
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import people/actor as person_actor
import people/attempt
import people/check_person/handler as check_person
import people/check_session/handler as check_session
import people/database
import people/disable_person/handler as disable_person
import people/domain
import people/expect_person/postgres as expected
import people/grant_store
import people/language/postgres as languages
import people/list_people/handler as list_people
import people/ports
import people/provider
import people/refusal
import people/resume_session/handler as resume_session
import people/secret
import people/session_store
import people/sign_everyone_out/postgres as sign_everyone_out_postgres
import people/sign_in_company/handler as sign_in_company
import people/sign_in_local/handler as sign_in_local
import people/sign_out/handler as sign_out
import pog

/// Seconds after which a browser may forget its cookies.
pub const session_seconds = domain.age_limit

/// Seconds within which a browser has to come back from the provider.
pub const attempt_seconds = domain.attempt_limit

/// `id` is permanent; `issuer` and `subject` identify the person at the provider.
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

/// A visitor and the form key that other sites cannot read.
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
  TryAgain(detail: String)
  Failed(detail: String)
}

/// The database used for people and sessions. Other packages only pass it on.
pub type Store =
  database.Scope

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
    /// A claim that distinguishes the company's people at a shared provider.
    required_claim: Option(#(String, String)),
    /// Seals the background grants. With another one they are lost.
    grant_secret: String,
  )
}

/// People and sessions in the database of the hub.
pub const postgres = database.postgres

/// The people store inside the caller's open transaction.
pub const in_transaction = database.in_transaction

/// Loads provider settings and keys in the background; until then, sign-ins wait.
pub fn supervised(settings: Settings) -> ChildSpecification(Nil) {
  provider.supervised(settings.issuer)
}

/// The provider whose settings `supervised` loads. Start that first, with the
/// same `settings`.
pub fn provider(settings: Settings) -> Provider {
  observed_provider(settings, seen: fn(_, _) { Ok(Nil) })
}

/// `seen` of `observed_provider` could not keep what it was told.
pub type Unrecorded {
  Unrecorded
}

/// `seen` gets the claims by name and the subject before the sign-in is written,
/// and again at each later word of the provider. A missing claim is `None`; an
/// error allows the person to try again.
pub fn observed_provider(
  settings: Settings,
  seen seen: fn(fn(String) -> Option(String), String) -> Result(Nil, Unrecorded),
) -> Provider {
  provider.provider(
    worker: provider.Supervised,
    issuer: settings.issuer,
    client_id: settings.client_id,
    client_secret: settings.client_secret,
    redirect_uri: settings.redirect_uri,
    scopes: settings.scopes,
    params: settings.params,
    required_claim: settings.required_claim,
    grant_secret: settings.grant_secret,
    seen:,
  )
}

/// What a provider says about a person.
pub type Confirmed {
  Confirmed(subject: String, name: String, refresh_token: Option(String))
}

/// A provider of another kind or a stand-in. `grant_url` gets `True` for silent
/// requests; `ProviderRefused` is the only answer that can end a session.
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
      ports.Confirmed(subject:, name:, verified_email: None, refresh_token:)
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

/// Reads the attempt cookie; `sign_in_company` checks that it is unused.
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

/// How the installation names the first administrator at the provider.
pub type FirstAdministrator {
  AdministratorSubject(String)
  AdministratorEmail(String)
}

/// Who enters without approval; the named first administrator may be let in
/// during bootstrap.
pub type Door {
  Everybody(first_administrator: Option(FirstAdministrator))
  ApprovedOnly(first_administrator: Option(FirstAdministrator))
}

/// Starts a session in the supplied store; an email bypass needs an appointment.
pub type OpenCompanySession =
  fn(Store, Bool) -> Result(SignedIn, Refusal)

/// Checks the answer from the provider before `open` can start a session.
pub fn sign_in_company(
  store: Store,
  provider: Provider,
  door door: Door,
  attempt attempt: Attempt,
  state state: String,
  code code: String,
  open open: fn(Option(FirstAdministrator), OpenCompanySession) ->
    Result(SignedIn, Refusal),
) -> Result(SignedIn, Refusal) {
  let secret = secret.new()
  let person_id = secret.new_id()
  use word <- result.try(
    sign_in_company.prepare(
      store,
      provider,
      secret,
      sign_in_company.Command(attempt:, state:, code:, person_id:),
    )
    |> result.map_error(fn(error) { refused(refusal.sign_in(error)) }),
  )
  let named = case door.first_administrator {
    Some(AdministratorSubject(subject)) as named if subject == word.subject ->
      named
    Some(AdministratorEmail(email)) as named
      if Some(email) == word.verified_email
    -> named
    None | Some(AdministratorSubject(_)) | Some(AdministratorEmail(_)) -> None
  }
  use store, bootstrap <- open(named)
  let mode = case door {
    Everybody(..) -> domain.Everybody
    ApprovedOnly(..) -> domain.ApprovedOnly
  }
  sign_in_company.start(
    store,
    word,
    domain.admission(mode, bootstrap && option.is_some(named)),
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
  resume_session.handle(store, provider, secret, unattended:)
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

/// Whether new work may start. Only `MayStart` is a yes.
pub type Start {
  MayStart
  /// Somebody else asks the provider at this moment: ask again soon.
  AskAgain
  /// The provider is silent.
  NoAnswer(detail: String)
}

/// Whether the hub may ask the provider about a person who is away.
pub type Grant {
  Given
  /// The person took it back, and a sign-in must not bring it again.
  Withdrawn
  /// Never given, or lost at the provider.
  Absent
}

/// Like `people_background.may_go_on` without a question to the provider, for
/// a transaction. An unknown, waiting or disabled person is a no. A person of
/// a company needs the provider's word from the last ten hours, and a refusal
/// takes it away.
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
  case grant_store.lock_person(transaction, person_id) {
    Ok(True) -> is_active(in_transaction(transaction), person_id:)
    Ok(False) -> Ok(False)
    Error(reason) -> Error(store_refused(reason))
  }
}

/// Hold the same person row as `lock_active`, without waiting for a writer.
pub const try_hold_person = grant_store.try_hold_person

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
  case session_store.read_person(store, person_id) {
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

/// The person of this subject, written and let in when they were never here, for
/// a directory that gives roles before they sign in. This checks no right.
pub fn expect(
  database: pog.Connection,
  issuer issuer: String,
  subject subject: String,
  name name: String,
) -> Result(Expected, Refusal) {
  let shown = domain.shown_name(name, subject)
  expected.expect(database, secret.new_id(), issuer, subject, shown)
  |> result.map(expected_person)
  |> result.map_error(store_refused)
}

/// The same for each of these subjects who is here. It waits for nobody.
pub fn find_expected(
  database: pog.Connection,
  issuer issuer: String,
  subjects subjects: List(String),
) -> Result(List(#(String, Expected)), Refusal) {
  expected.find(database, issuer, subjects)
  |> result.map(list.map(_, fn(one) { #(one.0, expected_person(one.1)) }))
  |> result.map_error(store_refused)
}

fn expected_person(found: #(String, Bool, Bool)) -> Expected {
  let #(person_id, disabled, admitted) = found
  let admission = case disabled, admitted {
    True, _ -> ShutOut
    False, True -> LetIn
    False, False -> Waits
  }
  Expected(person_id:, admission:)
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

/// Makes an admitted person wait again, as one who never was let in. It takes
/// nothing from them, so letting them in gives all of it back. A repeat changes
/// and records nothing, and neither does one for a person who is shut out.
pub fn set_aside(
  store: Store,
  person_id person_id: String,
  by by: audit.Actor,
) -> Result(Nil, Refusal) {
  let actor = person_actor.from_audit(by)
  disable_person.set_aside(store, person_id, actor)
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
