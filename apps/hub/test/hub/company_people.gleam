//// People and teams for the tests of limits and reports.

import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/first_administrator
import people.{type Person}
import pog
import rights

/// Somebody of a company who has just signed in.
pub fn someone(db: pog.Connection, name: String) -> Person {
  let open = people.Everybody(first_administrator: None)
  let assert #(_, Ok(people.SignedIn(person:, ..))) = sign_in(db, name, open)
  person
}

/// Somebody whom the provider knows and no administrator has let in.
pub fn waiting(db: pog.Connection, name: String) -> Person {
  let door = people.ApprovedOnly(first_administrator: None)
  let assert #(subject, Error(people.AwaitingApproval)) =
    sign_in(db, name, door)
  let assert Ok(everybody) = people.everybody(people.postgres(db))
  let assert Ok(listed) =
    list.find(everybody, fn(listed) { listed.person.subject == subject })
  assert listed.standing == people.Waiting
  listed.person
}

/// A subject of its own for each call, and the answer to its sign-in.
fn sign_in(
  db: pog.Connection,
  name: String,
  door: people.Door,
) -> #(String, Result(people.SignedIn, people.Refusal)) {
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  let word = people.Confirmed(subject:, name:, refresh_token: None)
  let provider =
    people.custom_provider(
      issuer: "https://login.example",
      sign_in_url: fn(_) { Ok("https://login.example") },
      exchange: fn(_, _) { Ok(word) },
      refresh: fn(_, _) { Ok(word) },
    )
  let attempt = people.new_attempt()
  let state = people.attempt_state(attempt)
  let answer =
    people.sign_in_company(
      people.postgres(db),
      provider,
      door:,
      attempt:,
      state:,
      code: "code",
    )
  #(subject, answer)
}

/// Runs with the id of an administrator. One who was appointed here is removed
/// again: another test names the first one.
pub fn with_administrator(db: pog.Connection, run: fn(String) -> Nil) -> Nil {
  let store = rights.postgres(db)
  let person = someone(db, "Admin").id
  case rights.first_administrator(store, person:) {
    Ok(_) -> {
      run(person)
      let assert Ok(Nil) =
        rights.remove_person(store, member: person, by: "installation")
      Nil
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
pub fn appointed(db: pog.Connection, person: String, run: fn() -> Nil) -> Nil {
  let assert Ok(Nil) = first_administrator.appoint(db, person)
  run()
  let assert Ok(Nil) =
    rights.remove_person(
      rights.postgres(db),
      member: person,
      by: "installation",
    )
  Nil
}

/// A new team with this member.
pub fn team_of(db: pog.Connection, admin: String, member: String) -> String {
  let store = rights.postgres(db)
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
