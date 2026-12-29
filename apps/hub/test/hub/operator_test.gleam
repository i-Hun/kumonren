//// The commands for people on a real database. One test: an installation has one
//// first administrator.

import audit
import gleam/option.{None}
import gleam/result
import gleam/string
import hub/action_log_support as log
import hub/company_people
import hub/operator.{Disable, Enable, ListPeople, NameAdministrator}
import hub/support
import people
import pog
import rights

fn administers(database: pog.Connection, person: String) -> Bool {
  rights.check(
    rights.postgres(database),
    person:,
    action: rights.Publish,
    scope: "company",
  )
  |> result.is_ok
}

pub fn the_installation_names_and_shuts_out_people_test() -> Nil {
  use database <- support.with_database
  let store = rights.postgres(database)
  let local = people.local_user.id
  let assert Ok(_) = rights.first_administrator(store, person: local)
  let ann = company_people.someone(database, "Ann").id
  let bob = company_people.someone(database, "Bob\n\u{1b}[2J").id

  // The local user leaves when the company comes.
  let assert Ok(_) = operator.run(database, NameAdministrator(ann))
  assert administers(database, ann)
  assert !administers(database, local)
  let assert Ok(_) = operator.run(database, NameAdministrator(ann))
  let assert Error(_) = operator.run(database, NameAdministrator(bob))
  assert !administers(database, bob)

  let start = log.mark(database)
  let assert Ok(_) = operator.run(database, Disable(ann))
  assert people.is_active(people.postgres(database), person_id: ann)
    == Ok(False)
  assert !administers(database, ann)
  let assert Error(_) = operator.run(database, NameAdministrator(ann))
  let assert Ok(_) = operator.run(database, NameAdministrator(bob))
  let assert Ok(_) = operator.run(database, Enable(ann))
  assert !administers(database, ann)
  assert log.who(log.targeting(log.after(database, start), "person/" <> ann))
    == [
      #("person.disabled", audit.Installation, None, audit.Done),
      #("person.enabled", audit.Installation, None, audit.Done),
    ]

  let assert Ok(text) = operator.run(database, ListPeople)
  assert string.contains(text, ann <> "  signed out  \"Ann\"")
  assert string.contains(text, bob <> "  active  \"Bob\\n")
  assert !string.contains(text, "\u{1b}")
  let assert Ok(_) = operator.run(database, Disable(bob))
  Nil
}

pub fn nobody_unknown_is_named_or_shut_out_test() -> Nil {
  use database <- support.with_database
  let assert Error(_) = operator.run(database, NameAdministrator("nobody"))
  let assert Error(_) = operator.run(database, Disable("nobody"))
  let assert Error(_) = operator.run(database, Enable("nobody"))
  let assert Error(_) = operator.run(database, Disable(people.local_user.id))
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
