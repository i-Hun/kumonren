//// People and teams for the tests of limits and reports.

import gleam/bit_array
import gleam/crypto
import gleam/option.{None, Some}
import gleam/string
import people.{type Person}
import pog
import rights

/// Somebody of a company who has just signed in.
pub fn someone(db: pog.Connection, name: String) -> Person {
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
  let assert Ok(people.SignedIn(person:, ..)) =
    people.sign_in_company(
      people.postgres(db),
      provider,
      attempt:,
      state:,
      code: "code",
    )
  person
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
