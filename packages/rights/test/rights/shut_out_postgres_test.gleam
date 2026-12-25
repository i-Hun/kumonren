//// An administrator who takes every role of a person away, on a real
//// PostgreSQL. `DATABASE_URL` must point at a disposable database with every
//// migration applied.

import audit
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import pog
import rights.{Denied, Done, Lead, Member, NotFound}
import rights/action_log
import rights/db
import rights/db/sql

/// `eve` is an administrator already, `ann` becomes one too.
fn appoint_ann(store: rights.Store) -> Nil {
  let assert Ok(changes) =
    rights.list_roles(store, scope: "company", person: "eve")
  let seen =
    list.fold(changes, 0, fn(last, change) {
      case change.member == "ann" {
        True -> change.number
        False -> last
      }
    })
  let assert Ok(Done) =
    db.change(store, "company", "ann", Some(Lead), seen, "eve")
  Nil
}

fn administers(store: rights.Store, person: String) -> Bool {
  rights.require_administrator(store, person:) == Ok(Nil)
}

pub fn an_administrator_takes_every_role_away_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let team = db.team_of_ann(store)
  appoint_ann(store)
  assert rights.shut_out(store, member: "ann", by: "eve") == Ok(Nil)
  assert !administers(store, "ann")
  assert db.check(store, "ann", rights.Use, team) == Error(NotFound)
  let changes = [#("ann", Some(Lead), "eve"), #("ann", None, "eve")]
  assert db.roles(store, team) == changes
  // Nothing is left to take away, so nothing is written.
  assert rights.shut_out(store, member: "ann", by: "eve") == Ok(Nil)
  assert db.roles(store, team) == changes
}

pub fn nobody_else_shuts_a_person_out_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let team = db.team_of_ann(store)
  let assert Ok(Done) = db.change(store, team, "bob", Some(Member), 0, "ann")
  let before = list.length(action_log.about(db, "company"))
  // The lead of the team of `bob` is no administrator.
  assert rights.shut_out(store, member: "bob", by: "ann") == Error(Denied)
  assert db.check(store, "bob", rights.Use, team) == Ok(Nil)
  assert list.drop(action_log.who(db, "company"), before)
    == [#("role.changed", audit.Person("ann"), None, audit.Denied)]
}

pub fn the_last_administrator_stays_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let team = db.team_of_ann(store)
  let leave = fn() { rights.shut_out(store, member: "eve", by: "eve") }
  let assert Ok(Done) = db.change(store, team, "eve", Some(Member), 0, "ann")
  assert leave() == Error(rights.LastAdministrator)
  assert administers(store, "eve")
  assert db.check(store, "eve", rights.Use, team) == Ok(Nil)
  appoint_ann(store)
  assert leave() == Ok(Nil)
  assert !administers(store, "eve")
  assert administers(store, "ann")
}

/// Each sees the other as an administrator before the lock is free, so without
/// it both would leave.
pub fn two_administrators_who_shut_each_other_out_leave_one_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let assert Ok(Done) = rights.first_administrator(store, person: "eve")
  appoint_ann(store)
  let assert Ok(answers) =
    pog.transaction(db, fn(tx) {
      let assert Ok(_) = sql.hold_company(tx)
      let answers =
        list.map([#("ann", "eve"), #("eve", "ann")], fn(pair) {
          db.start(fn() { rights.shut_out(store, member: pair.0, by: pair.1) })
        })
      wait_for_both(tx, 200)
      Ok(answers)
    })
  let answers = list.map(answers, db.answer)
  assert list.count(answers, fn(answer) { answer == Ok(Nil) }) == 1
  assert list.count(answers, fn(answer) { answer == Error(Denied) }) == 1
  assert list.count(["ann", "eve"], administers(store, _)) == 1
}

/// Only one of them is seen: the other one waits behind them, not behind us.
fn wait_for_both(tx: pog.Connection, tries: Int) -> Nil {
  let assert Ok(found) = sql.waiting(tx)
  case found.rows, tries {
    [], 0 -> panic as "nobody waits for the lock"
    [], _ -> {
      process.sleep(10)
      wait_for_both(tx, tries - 1)
    }
    // Time for the other one to come to the lock too.
    _, _ -> process.sleep(300)
  }
}
