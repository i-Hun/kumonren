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
  let ann = company_people.someone(db, "Ann").id
  let bob = company_people.someone(db, "Bob\n\u{1b}[2J").id

  // The local user leaves when the company comes.
  let assert Ok(_) = operator.run(db, NameAdministrator(ann))
  assert administers(db, ann)
  assert !administers(db, local)
  let assert Ok(_) = operator.run(db, NameAdministrator(ann))
  let assert Error(_) = operator.run(db, NameAdministrator(bob))
  assert !administers(db, bob)

  let start = log.mark(db)
  let assert Ok(_) = operator.run(db, Disable(ann))
  assert people.is_active(people.postgres(db), person_id: ann) == Ok(False)
  assert !administers(db, ann)
  let assert Error(_) = operator.run(db, NameAdministrator(ann))
  let assert Ok(_) = operator.run(db, NameAdministrator(bob))
  let assert Ok(_) = operator.run(db, Enable(ann))
  assert !administers(db, ann)
  assert log.who(log.targeting(log.after(db, start), "person/" <> ann))
    == [
      #("person.disabled", audit.Installation, None, audit.Done),
      #("person.enabled", audit.Installation, None, audit.Done),
    ]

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
