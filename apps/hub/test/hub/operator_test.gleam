//// The commands for people on a real database. One test: an installation has one
//// first administrator.

import gleam/bit_array
import gleam/crypto
import gleam/option.{None}
import gleam/result
import gleam/string
import hub/operator.{Disable, Enable, ListPeople, NameAdministrator}
import hub/support
import people.{type Person}
import pog
import rights

/// Somebody of a company who has just signed in.
fn someone(db: pog.Connection, name: String) -> Person {
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  let word = people.Confirmed(subject:, name:, refresh_token: None)
  let provider =
    people.custom_provider(
      issuer: "https://login.example",
      fresh_seconds: 300,
      grant_secret: "a secret of the tests",
      grant_url: fn(_, _) { Ok("https://login.example") },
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

fn administers(db: pog.Connection, person: String) -> Bool {
  rights.check(
    rights.postgres(db),
    person:,
    action: rights.Publish,
    scope: "company",
  )
  |> result.is_ok
}

pub fn the_installation_names_and_shuts_out_people_test() -> Nil {
  use db <- support.with_database
  let store = rights.postgres(db)
  let local = people.local_user.id
  let assert Ok(_) = rights.first_administrator(store, person: local)
  let ann = someone(db, "Ann").id
  let bob = someone(db, "Bob\n\u{1b}[2J").id

  // The local user leaves when the company comes.
  let assert Ok(_) = operator.run(db, NameAdministrator(ann))
  assert administers(db, ann)
  assert !administers(db, local)
  let assert Ok(_) = operator.run(db, NameAdministrator(ann))
  let assert Error(_) = operator.run(db, NameAdministrator(bob))
  assert !administers(db, bob)

  let assert Ok(_) = operator.run(db, Disable(ann))
  assert people.is_active(people.postgres(db), person_id: ann) == Ok(False)
  assert !administers(db, ann)
  let assert Error(_) = operator.run(db, NameAdministrator(ann))
  let assert Ok(_) = operator.run(db, NameAdministrator(bob))
  let assert Ok(_) = operator.run(db, Enable(ann))
  assert !administers(db, ann)

  let assert Ok(text) = operator.run(db, ListPeople)
  assert string.contains(text, ann <> "  signed out  \"Ann\"")
  assert string.contains(text, bob <> "  active  \"Bob\\n")
  assert !string.contains(text, "\u{1b}")
  let assert Ok(_) = operator.run(db, Disable(bob))
  Nil
}

pub fn nobody_unknown_is_named_or_shut_out_test() -> Nil {
  use db <- support.with_database
  let assert Error(_) = operator.run(db, NameAdministrator("nobody"))
  let assert Error(_) = operator.run(db, Disable("nobody"))
  let assert Error(_) = operator.run(db, Enable("nobody"))
  let assert Error(_) = operator.run(db, Disable(people.local_user.id))
  Nil
}

pub fn a_command_is_read_whole_test() -> Nil {
  assert operator.parse(["people"]) == Ok(ListPeople)
  assert operator.parse(["disable", "ann"]) == Ok(Disable("ann"))
  assert operator.parse(["disable"])
    == Error(operator.UnknownCommand(["disable"]))
  assert operator.parse(["disable", "ann", "bob"])
    == Error(operator.UnknownCommand(["disable", "ann", "bob"]))
}
