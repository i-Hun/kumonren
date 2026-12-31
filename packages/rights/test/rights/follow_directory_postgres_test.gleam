//// The roles of the company directory on a real PostgreSQL. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import audit
import gleam/list
import gleam/option.{Some}
import pog
import rights.{Auditor, Gone, Grant, Lead, Member, Operator, Wants}
import rights/action_log
import rights/database

fn follow(connection: pog.Connection, directory: rights.Directory) -> Nil {
  follow_as(connection, "bob", directory)
}

fn follow_as(
  connection: pog.Connection,
  member: String,
  directory: rights.Directory,
) -> Nil {
  let assert Ok(Ok(Nil)) =
    pog.transaction(connection, fn(transaction) {
      Ok(rights.follow_directory_in(transaction, member:, directory:))
    })
  Nil
}

pub fn a_group_makes_its_team_and_gives_the_role_once_test() -> Nil {
  use connection <- database.with_db
  let store = rights.postgres(connection)
  let _ = database.team_of_ann(store)
  let team = "team/" <> database.fresh()
  let wants = Wants([Grant(team, Member)])
  follow(connection, wants)
  follow(connection, wants)
  assert database.check(store, "bob", rights.Write, team) == Ok(Nil)
  assert database.roles(store, team) == [#("bob", Some(Member), "directory")]
  // The log names the installation: no person did this.
  assert list.map(action_log.who(connection, team), fn(entry) {
      #(entry.0, entry.1)
    })
    == [
      #("team.created", audit.Installation),
      #("role.changed", audit.Installation),
    ]
  follow(connection, Gone)
  assert database.check(store, "bob", rights.Use, team)
    == Error(rights.NotFound)
}

pub fn the_last_administrator_is_not_taken_away_test() -> Nil {
  use connection <- database.with_db
  let store = rights.postgres(connection)
  follow(connection, Wants([Grant("company", Lead)]))
  assert rights.require_administrator(store, person: "bob") == Ok(Nil)
  follow(connection, Wants([]))
  follow(connection, Gone)
  assert rights.require_administrator(store, person: "bob") == Ok(Nil)
  let assert Ok(rights.Done) =
    database.change(store, "company", "eve-2", Some(Lead), 0, "bob")
  follow(connection, Gone)
  assert rights.require_administrator(store, person: "bob")
    == Error(rights.Denied)
}

pub fn only_teams_and_administrators_can_be_given_test() -> Nil {
  assert rights.can_be_given(Grant("team/a", Member))
  assert rights.can_be_given(Grant("company", Lead))
  assert !rights.can_be_given(Grant("company", Member))
  assert !rights.can_be_given(Grant("personal/bob", Lead))
  assert !rights.can_be_given(Grant("team/A B", Lead))
}

/// Else the directory would take the role away with its own group. An
/// administrator takes it away first when the directory is to give another.
pub fn a_company_role_that_an_administrator_gave_outlives_the_groups_test() -> Nil {
  use connection <- database.with_db
  let store = rights.postgres(connection)
  let _ = database.team_of_ann(store)
  let person = database.fresh()
  let assert Ok(rights.Done) =
    database.change(store, "company", person, Some(Auditor), 0, "eve")
  list.each(
    [
      Wants([Grant("company", Operator)]),
      Wants([Grant("company", Lead)]),
      Wants([]),
    ],
    fn(directory) {
      follow_as(connection, person, directory)
      assert database.roles(store, "company")
        |> list.contains(#(person, Some(Auditor), "eve"))
    },
  )
}
