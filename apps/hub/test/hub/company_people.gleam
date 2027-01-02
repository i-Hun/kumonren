//// People and teams for the tests of limits and reports.

import exception
import gleam/bit_array
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/uri
import hub/context.{type Context, Context}
import hub/first_administrator
import hub/key_owner
import people.{type Person}
import people_background as away
import pog
import rights

/// Somebody of a company who has just signed in.
pub fn someone(database: pog.Connection, name: String) -> Person {
  let open = people.Everybody(first_administrator: None)
  let assert #(_, Ok(people.SignedIn(person:, ..))) =
    sign_in(database, name, open)
  person
}

/// Somebody whom the provider knows and no administrator has let in.
pub fn waiting(database: pog.Connection, name: String) -> Person {
  let door = people.ApprovedOnly(first_administrator: None)
  let assert #(subject, Error(people.AwaitingApproval)) =
    sign_in(database, name, door)
  let assert Ok(everybody) = people.everybody(people.postgres(database))
  let assert Ok(listed) =
    list.find(everybody, fn(listed) { listed.person.subject == subject })
  assert listed.status == people.Waiting
  listed.person
}

/// A subject of its own for each call, and the answer to its sign-in.
fn sign_in(
  database: pog.Connection,
  name: String,
  door: people.Door,
) -> #(String, Result(people.SignedIn, people.Refusal)) {
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  let word = people.Confirmed(subject:, name:, refresh_token: None)
  let provider = provider(300, fn(_) { Ok(word) }, fn(_) { Ok(word) })
  let attempt = people.new_attempt()
  let state = people.attempt_state(attempt)
  let store = people.postgres(database)
  let answer =
    people.sign_in_company(
      store,
      provider,
      door:,
      attempt:,
      state:,
      code: "code",
      open: fn(_, start) { start(store, False) },
    )
  #(subject, answer)
}

/// Runs with the id of an administrator. One who was appointed here is removed
/// again, also when an assertion fails: another test names the first one. A
/// call inside another one gets the local user, who is no administrator.
pub fn with_administrator(
  database: pog.Connection,
  run: fn(String) -> Nil,
) -> Nil {
  let store = rights.postgres(database)
  let person = someone(database, "Admin").id
  case rights.first_administrator(store, person:) {
    Ok(_) -> {
      use <- exception.defer(fn() {
        let assert Ok(Nil) =
          rights.remove_person(store, member: person, by: "installation")
      })
      run(person)
    }
    Error(rights.AdministratorExists) -> run(people.local_user.id)
    Error(rights.Invalid(_))
    | Error(rights.NotFound)
    | Error(rights.Denied)
    | Error(rights.TeamExists)
    | Error(rights.RoleChanged)
    | Error(rights.LastAdministrator)
    | Error(rights.TryAgain)
    | Error(rights.Failed(_)) -> panic as "no administrator"
  }
}

/// Runs while this person is the administrator, as the setting would name them.
/// Another test names the next one.
pub fn appointed(
  database: pog.Connection,
  person: String,
  run: fn() -> Nil,
) -> Nil {
  let assert Ok(Nil) = first_administrator.appoint(database, person)
  run()
  let assert Ok(Nil) =
    rights.remove_person(
      rights.postgres(database),
      member: person,
      by: "installation",
    )
  Nil
}

/// A new team with this member.
pub fn team_of(
  database: pog.Connection,
  admin: String,
  member: String,
) -> String {
  let store = rights.postgres(database)
  let random = crypto.strong_random_bytes(6) |> bit_array.base16_encode
  let name = "t-" <> string.lowercase(random)
  let assert Ok(_) = rights.create_team(store, team: name, person: admin)
  let assert Ok(_) =
    rights.change_role(
      store,
      scope: "team/" <> name,
      member:,
      role: Some(rights.Member),
      seen: 0,
      person: admin,
    )
  name
}

/// The address of the stand-in where a browser signs in, up to its state.
pub const sign_in_page = "https://login.example/authorize?state="

/// Where it goes for the background grant without a word to the person.
pub const silent_page = "https://login.example/silent?state="

/// And where the person chose to give the grant.
pub const grant_page = "https://login.example/consent?state="

/// A stand-in for the provider of the company: what it says about a code and
/// about the subject of a refresh token. The hub takes that word for `fresh_seconds`.
pub fn provider(
  fresh_seconds: Int,
  exchange: fn(String) -> Result(people.Confirmed, people.Refusal),
  refresh: fn(String) -> Result(people.Confirmed, people.Refusal),
) -> people.Provider {
  provider_under("a secret of the tests", fresh_seconds, exchange, refresh)
}

/// The same provider under another secret that seals grants.
pub fn provider_under(
  grant_secret: String,
  fresh_seconds: Int,
  exchange: fn(String) -> Result(people.Confirmed, people.Refusal),
  refresh: fn(String) -> Result(people.Confirmed, people.Refusal),
) -> people.Provider {
  let page = fn(address, attempt) {
    Ok(address <> uri.percent_encode(people.attempt_state(attempt)))
  }
  people.custom_provider(
    issuer: "https://login.example",
    fresh_seconds:,
    grant_secret:,
    sign_in_url: page(sign_in_page, _),
    grant_url: fn(attempt, silent) {
      case silent {
        True -> page(silent_page, attempt)
        False -> page(grant_page, attempt)
      }
    },
    exchange: fn(code, _) { exchange(code) },
    refresh: fn(_, subject) { refresh(subject) },
  )
}

/// The hub of this company, as `context.build` connects one.
pub fn hub_of(context: Context, provider: people.Provider) -> Context {
  let company = Some(provider)
  Context(
    ..context,
    company:,
    is_active: key_owner.or_service(
      away.may_go_on(context.people, company, _),
      service: True,
    ),
    may_start: key_owner.or_service(
      away.may_start(context.people, company, _),
      service: people.MayStart,
    ),
  )
}

/// Makes this member of the team its lead.
pub fn lead(
  database: pog.Connection,
  admin: String,
  team: String,
  member: String,
) -> Nil {
  let store = rights.postgres(database)
  let scope = "team/" <> team
  let assert Ok(changes) = rights.list_roles(store, scope:, person: admin)
  let seen =
    list.fold(changes, 0, fn(seen, change) {
      case change.member == member {
        True -> int.max(seen, change.number)
        False -> seen
      }
    })
  let role = Some(rights.Lead)
  let assert Ok(_) =
    rights.change_role(store, scope:, member:, role:, seen:, person: admin)
  Nil
}

/// Runs with the local user as the administrator in place of this one.
pub fn local_administrator(
  database: pog.Connection,
  admin: String,
  run: fn() -> Nil,
) -> Nil {
  let store = rights.postgres(database)
  let assert Ok(Nil) =
    rights.remove_person(store, member: admin, by: "installation")
  let local = people.local_user.id
  let assert Ok(_) = rights.first_administrator(store, person: local)
  run()
  let assert Ok(Nil) =
    rights.remove_person(store, member: local, by: "installation")
  Nil
}
