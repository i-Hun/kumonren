//// Every change of a role is in the action log, and a refused attempt too.

import audit
import gleam/list
import gleam/option.{None, Some}
import pog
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

pub fn the_caller_owns_refused_actions_in_its_transaction_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert Ok(Done) =
    database.change(store, team, "bob", Some(Member), 0, "ann")
  let name = database.fresh()
  let company = action_log.who(database, "company")
  let team_log = action_log.who(database, team)
  let assert Error(pog.TransactionRolledBack(Nil)) =
    pog.transaction(database, fn(transaction) {
      let within = rights.in_transaction(transaction)
      assert rights.create_team(within, team: name, person: "bob")
        == Error(Denied)
      assert database.change(within, team, "dan", Some(Lead), 0, "bob")
        == Error(Denied)
      assert rights.shut_out(within, member: "ann", by: "bob") == Error(Denied)
      assert action_log.who(transaction, "team/" <> name) == []
      assert action_log.who(transaction, team) == team_log
      assert action_log.who(transaction, "company") == company
      Error(Nil)
    })
  assert action_log.who(database, "team/" <> name) == []
  assert action_log.who(database, team) == team_log
  assert action_log.who(database, "company") == company
}

pub fn successful_writes_belong_to_the_callers_transaction_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let name = database.fresh()
  let scope = "team/" <> name
  let assert Error(pog.TransactionRolledBack(Nil)) =
    pog.transaction(database, fn(transaction) {
      let within = rights.in_transaction(transaction)
      assert rights.first_administrator(within, person: "eve") == Ok(Done)
      assert rights.create_team(within, team: name, person: "eve") == Ok(Done)
      assert database.change(within, scope, "ann", Some(Lead), 0, "eve")
        == Ok(Done)
      assert rights.check(within, person: "ann", action: rights.Publish, scope:)
        == Ok(Nil)
      assert rights.open_session(within, person: "ann", name:, new_id: name)
        == Ok(name)
      assert rights.session_owner(within, session_id: name) == Ok("ann")
      assert rights.shut_out(within, member: "ann", by: "eve") == Ok(Nil)
      assert rights.check(within, person: "ann", action: rights.Publish, scope:)
        == Error(rights.NotFound)
      Error(Nil)
    })
  assert rights.require_administrator(store, person: "eve") == Error(Denied)
  assert rights.scope_exists(store, scope:) == Ok(False)
  assert rights.session_owner(store, session_id: name) == Error(rights.NotFound)
  assert action_log.who(database, scope) == []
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
