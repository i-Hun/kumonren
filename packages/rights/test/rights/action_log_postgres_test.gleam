//// Every change of a role is in the action log, and a refused attempt too.

import audit
import gleam/list
import gleam/option.{None, Some}
import rights.{Denied, Done, Lead, Member, Repeated}
import rights/action_log
import rights/database

pub fn a_change_of_a_role_names_who_made_it_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  assert database.change(store, team, "bob", Some(Member), 0, "ann") == Ok(Done)
  assert database.change(store, team, "bob", Some(Member), 0, "ann")
    == Ok(Repeated)
  assert database.change(store, team, "bob", Some(Lead), 1, "bob")
    == Error(Denied)
  assert database.change(store, team, "bob", None, 1, "ann") == Ok(Done)
  assert action_log.who(database, team)
    == [
      #("team.created", audit.Person("eve"), None, audit.Done),
      #("role.changed", audit.Person("eve"), None, audit.Done),
      #("role.changed", audit.Person("ann"), None, audit.Done),
      #("role.changed", audit.Person("bob"), None, audit.Denied),
      #("role.changed", audit.Person("ann"), None, audit.Done),
    ]
}

pub fn a_refused_new_team_is_recorded_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let name = database.fresh()
  assert rights.create_team(store, team: name, person: "bob") == Error(Denied)
  assert action_log.who(database, "team/" <> name)
    == [#("team.created", audit.Person("bob"), None, audit.Denied)]
}

pub fn the_installation_appoints_and_removes_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let person = database.fresh()
  let before = list.length(action_log.about(database, "company"))
  assert rights.first_administrator(store, person:) == Ok(Done)
  assert rights.remove_person(store, member: person, by: "installation")
    == Ok(Nil)
  // Nothing is left to take, so nothing is written.
  assert rights.remove_person(store, member: person, by: "installation")
    == Ok(Nil)
  let written = list.drop(action_log.about(database, "company"), before)
  assert list.map(written, fn(action) { #(action.actor, action.facts) })
    |> list.length
    == 2
  assert list.all(written, fn(action) { action.actor == audit.Installation })
}
