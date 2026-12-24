//// Roles on a real PostgreSQL. `DATABASE_URL` must point at a disposable
//// database with every migration applied.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import pog
import rights.{Denied, Done, Lead, Member, NotFound, Repeated}
import rights/db
import rights/db/sql
import rights/domain
import rights/postgres as shared
import storage

pub fn a_role_works_until_it_is_taken_away_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let team = db.team_of_ann(store)
  assert db.check(store, "bob", rights.Use, team) == Error(NotFound)
  assert db.change(store, team, "bob", Some(Member), 0, "ann") == Ok(Done)
  assert db.check(store, "bob", rights.Write, team) == Ok(Nil)
  assert db.check(store, "bob", rights.Publish, team) == Error(Denied)
  assert db.change(store, team, "bob", Some(Lead), 1, "ann") == Ok(Done)
  assert db.check(store, "bob", rights.Publish, team) == Ok(Nil)
  assert rights.scopes(store, person: "bob", action: rights.Publish)
    == Ok(["personal/bob", team])
  assert db.change(store, team, "bob", None, 2, "ann") == Ok(Done)
  assert db.check(store, "bob", rights.Use, team) == Error(NotFound)
  assert rights.scopes(store, person: "bob", action: rights.Use)
    == Ok(["personal/bob", "company"])
  assert db.roles(store, team)
    == [
      #("ann", Some(Lead), "eve"),
      #("bob", Some(Member), "ann"),
      #("bob", Some(Lead), "ann"),
      #("bob", None, "ann"),
    ]
}

pub fn only_the_lead_and_an_administrator_change_roles_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let team = db.team_of_ann(store)
  assert db.change(store, team, "bob", Some(Member), 0, "ann") == Ok(Done)
  assert db.change(store, team, "bob", Some(Lead), 1, "bob") == Error(Denied)
  assert db.change(store, team, "dan", Some(Member), 0, "bob") == Error(Denied)
  assert db.change(store, team, "dan", Some(Lead), 0, "dan") == Error(NotFound)
  assert db.change(store, "company", "ann", Some(Lead), 0, "ann")
    == Error(Denied)
  assert db.change(store, "team/no-such-team", "eve", Some(Lead), 0, "eve")
    == Error(NotFound)
  assert db.change(store, "personal/ann", "eve", Some(Lead), 0, "eve")
    == Error(NotFound)
  assert db.roles(store, team)
    == [#("ann", Some(Lead), "eve"), #("bob", Some(Member), "ann")]
}

pub fn an_administrator_sees_the_team_only_with_a_role_in_it_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let team = db.team_of_ann(store)
  assert db.check(store, "eve", rights.Use, team) == Error(NotFound)
  // They can let themselves in, and the record shows it.
  assert db.change(store, team, "eve", Some(Member), 0, "eve") == Ok(Done)
  assert db.check(store, "eve", rights.Use, team) == Ok(Nil)
  assert db.roles(store, team)
    == [#("ann", Some(Lead), "eve"), #("eve", Some(Member), "eve")]
}

/// Ann loses her role while her own change waits for the lock.
pub fn a_right_that_is_taken_away_is_not_used_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let team = db.team_of_ann(store)
  let assert Ok(scope) = domain.scope_from_text(team)
  let assert Ok(waiting) =
    storage.transaction(db, on_failure: shared.store_error, run: fn(tx) {
      let assert Ok(_) = sql.hold_company(tx)
      let waiting =
        db.start(fn() { db.change(store, team, "dan", Some(Lead), 0, "ann") })
      wait_for_it(tx, 200)
      let assert Ok(_) =
        shared.add_change(
          tx,
          scope,
          member: "ann",
          number: 2,
          role: None,
          person: "eve",
        )
      Ok(waiting)
    })
  assert db.answer(waiting) == Error(NotFound)
  assert db.roles(store, team)
    == [#("ann", Some(Lead), "eve"), #("ann", None, "eve")]
}

fn wait_for_it(tx: pog.Connection, tries: Int) -> Nil {
  let assert Ok(found) = sql.waiting(tx)
  case found.rows, tries {
    [], 0 -> panic as "nobody waits for the lock"
    [], _ -> {
      process.sleep(10)
      wait_for_it(tx, tries - 1)
    }
    _, _ -> Nil
  }
}

pub fn a_repeated_change_is_recorded_once_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let team = db.team_of_ann(store)
  let answers =
    db.at_once(list.repeat(
      fn() { db.change(store, team, "bob", Some(Member), 0, "ann") },
      10,
    ))
  assert list.count(answers, fn(answer) { answer == Ok(Done) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(Repeated) }) == 9
  assert db.roles(store, team)
    == [#("ann", Some(Lead), "eve"), #("bob", Some(Member), "ann")]
}

pub fn of_two_changes_at_once_the_second_looks_again_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let team = db.team_of_ann(store)
  let answers =
    db.at_once([
      fn() { db.change(store, team, "bob", Some(Member), 0, "ann") },
      fn() { db.change(store, team, "bob", Some(Lead), 0, "eve") },
    ])
  let last = case answers {
    [Ok(Done), Error(rights.RoleChanged)] -> #("bob", Some(Member), "ann")
    [Error(rights.RoleChanged), Ok(Done)] -> #("bob", Some(Lead), "eve")
    _ -> #("", None, "")
  }
  assert db.roles(store, team) == [#("ann", Some(Lead), "eve"), last]
}

pub fn the_database_keeps_every_change_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let team = db.team_of_ann(store)
  let assert Error(pog.PostgresqlError(..)) = sql.change_role(db, team)
  let assert Error(pog.PostgresqlError(..)) = sql.delete_roles(db, team)
  let assert Error(pog.PostgresqlError(..)) = sql.truncate_roles(db)
  let assert Error(pog.PostgresqlError(..)) = sql.delete_scope(db, team)
  assert db.roles(store, team) == [#("ann", Some(Lead), "eve")]
}

pub fn the_database_knows_the_roles_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let name = db.fresh()
  let assert Ok(_) = rights.first_administrator(store, person: "eve")
  let assert Ok(_) = rights.create_team(store, team: name, person: "eve")
  let assert Error(pog.ConstraintViolated(constraint: "role_is_known", ..)) =
    sql.insert_role(db, "team/" <> name, "owner")
  assert db.roles(store, "team/" <> name) == []
}
