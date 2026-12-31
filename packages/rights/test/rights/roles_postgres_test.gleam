//// Roles on a real PostgreSQL. `DATABASE_URL` must point at a disposable
//// database with every migration applied.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import pog
import rights.{Denied, Done, Lead, Member, NotFound, Repeated}
import rights/database
import rights/database/sql
import rights/domain
import rights/postgres as shared
import storage

pub fn a_role_works_until_it_is_taken_away_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team =
    database.initial_team(
      store,
      name: database.uuid(database),
      administrator: "eve",
      lead: "ann",
    )
  let member = "member-" <> database.uuid(database)
  let personal = "personal/" <> member
  assert database.check(store, member, rights.Use, team) == Error(NotFound)
  assert database.change(store, team, member, Some(Member), 0, "ann")
    == Ok(Done)
  assert database.check(store, member, rights.Write, team) == Ok(Nil)
  assert database.check(store, member, rights.Publish, team) == Error(Denied)
  assert database.change(store, team, member, Some(Lead), 1, "ann") == Ok(Done)
  assert database.check(store, member, rights.Publish, team) == Ok(Nil)
  assert rights.scopes(store, person: member, action: rights.Publish)
    == Ok([personal, team])
  assert database.change(store, team, member, None, 2, "ann") == Ok(Done)
  assert database.check(store, member, rights.Use, team) == Error(NotFound)
  assert rights.scopes(store, person: member, action: rights.Use)
    == Ok([personal, "company"])
  assert database.roles(store, team)
    == [
      #("ann", Some(Lead), "eve"),
      #(member, Some(Member), "ann"),
      #(member, Some(Lead), "ann"),
      #(member, None, "ann"),
    ]
}

pub fn only_the_lead_and_an_administrator_change_roles_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  assert database.change(store, team, "bob", Some(Member), 0, "ann") == Ok(Done)
  assert database.change(store, team, "bob", Some(Lead), 1, "bob")
    == Error(Denied)
  assert database.change(store, team, "dan", Some(Member), 0, "bob")
    == Error(Denied)
  assert database.change(store, team, "dan", Some(Lead), 0, "dan")
    == Error(NotFound)
  assert database.change(store, "company", "ann", Some(Lead), 0, "ann")
    == Error(Denied)
  assert database.change(
      store,
      "team/no-such-team",
      "eve",
      Some(Lead),
      0,
      "eve",
    )
    == Error(NotFound)
  assert database.change(store, "personal/ann", "eve", Some(Lead), 0, "eve")
    == Error(NotFound)
  assert database.roles(store, team)
    == [#("ann", Some(Lead), "eve"), #("bob", Some(Member), "ann")]
}

pub fn an_administrator_sees_the_team_only_with_a_role_in_it_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  assert database.check(store, "eve", rights.Use, team) == Error(NotFound)
  // They can let themselves in, and the record shows it.
  assert database.change(store, team, "eve", Some(Member), 0, "eve") == Ok(Done)
  assert database.check(store, "eve", rights.Use, team) == Ok(Nil)
  assert database.roles(store, team)
    == [#("ann", Some(Lead), "eve"), #("eve", Some(Member), "eve")]
}

/// Ann loses her role while her own change waits for the lock.
pub fn a_right_that_is_taken_away_is_not_used_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert Ok(scope) = domain.scope_from_text(team)
  let assert Ok(waiting) =
    storage.transaction(
      database,
      on_failure: shared.store_error,
      run: fn(transaction) {
        let assert Ok(_) = sql.hold_company(transaction)
        let waiting =
          database.start(fn() {
            database.change(store, team, "dan", Some(Lead), 0, "ann")
          })
        wait_for_it(transaction, 200)
        let assert Ok(_) =
          shared.add_change(
            transaction,
            scope,
            member: "ann",
            number: 2,
            role: None,
            person: "eve",
          )
        Ok(waiting)
      },
    )
  assert database.answer(waiting) == Error(NotFound)
  assert database.roles(store, team)
    == [#("ann", Some(Lead), "eve"), #("ann", None, "eve")]
}

fn wait_for_it(transaction: pog.Connection, tries: Int) -> Nil {
  let assert Ok(found) = sql.waiting(transaction)
  case found.rows, tries {
    [], 0 -> panic as "nobody waits for the lock"
    [], _ -> {
      process.sleep(10)
      wait_for_it(transaction, tries - 1)
    }
    _, _ -> Nil
  }
}

pub fn a_repeated_change_is_recorded_once_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let answers =
    database.at_once(list.repeat(
      fn() { database.change(store, team, "bob", Some(Member), 0, "ann") },
      10,
    ))
  assert list.count(answers, fn(answer) { answer == Ok(Done) }) == 1
  assert list.count(answers, fn(answer) { answer == Ok(Repeated) }) == 9
  assert database.roles(store, team)
    == [#("ann", Some(Lead), "eve"), #("bob", Some(Member), "ann")]
}

pub fn of_two_changes_at_once_the_second_looks_again_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let answers =
    database.at_once([
      fn() { database.change(store, team, "bob", Some(Member), 0, "ann") },
      fn() { database.change(store, team, "bob", Some(Lead), 0, "eve") },
    ])
  let last = case answers {
    [Ok(Done), Error(rights.RoleChanged)] -> #("bob", Some(Member), "ann")
    [Error(rights.RoleChanged), Ok(Done)] -> #("bob", Some(Lead), "eve")
    _ -> #("", None, "")
  }
  assert database.roles(store, team) == [#("ann", Some(Lead), "eve"), last]
}

pub fn the_database_keeps_every_change_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert Error(pog.PostgresqlError(..)) = sql.change_role(database, team)
  let assert Error(pog.PostgresqlError(..)) = sql.delete_roles(database, team)
  let assert Error(pog.PostgresqlError(..)) = sql.truncate_roles(database)
  let assert Error(pog.PostgresqlError(..)) = sql.delete_scope(database, team)
  assert database.roles(store, team) == [#("ann", Some(Lead), "eve")]
}

pub fn the_database_knows_the_roles_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let name = database.fresh()
  let assert Ok(_) = rights.first_administrator(store, person: "eve")
  let assert Ok(_) = rights.create_team(store, team: name, person: "eve")
  let assert Error(pog.ConstraintViolated(constraint: "role_is_known", ..)) =
    sql.insert_role(database, "team/" <> name, "owner")
  assert database.roles(store, "team/" <> name) == []
}
