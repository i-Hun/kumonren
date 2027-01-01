//// The roles of the company directory on a real PostgreSQL. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import audit
import gleam/erlang/process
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
  let _ = follow_all(connection, [#(member, directory)])
  Nil
}

fn follow_all(
  connection: pog.Connection,
  said: List(#(String, rights.Directory)),
) -> List(String) {
  let assert Ok(Ok(changed)) =
    pog.transaction(connection, fn(transaction) {
      Ok(rights.follow_directory_in(transaction, said, write: True))
    })
  changed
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

/// While somebody else changes a role, a person for whom nothing changes does not
/// wait, and a look at many never does.
pub fn only_a_change_waits_for_the_lock_of_the_company_test() -> Nil {
  use connection <- database.with_db
  let store = rights.postgres(connection)
  let _ = database.team_of_ann(store)
  let team = "team/" <> database.fresh()
  let wants = Wants([Grant(team, Member)])
  follow(connection, wants)
  let locked = process.new_subject()
  let done = process.new_subject()
  process.spawn(fn() {
    use transaction <- pog.transaction(connection)
    let assert Ok(Nil) =
      rights.check_locked(
        transaction,
        person: "eve",
        action: rights.Use,
        scope: "personal/eve",
      )
    let go = process.new_subject()
    process.send(locked, go)
    let assert Ok(Nil) = process.receive(go, 5000)
    Ok(Nil)
  })
  let assert Ok(go) = process.receive(locked, 5000)
  let all = [#("new", wants), #("bob", Wants([])), #("bob", wants)]
  assert rights.follow_directory_in(connection, all, write: False)
    == Ok(["bob", "new"])
  assert follow_all(connection, [#("bob", wants)]) == []
  process.spawn(fn() {
    process.send(done, follow_all(connection, [#("bob", Wants([]))]))
  })
  assert process.receive(done, 200) == Error(Nil)
  process.send(go, Nil)
  assert process.receive(done, 5000) == Ok(["bob"])
}

/// An administrator gives roles to somebody who leaves the company at the same
/// moment. Whoever gives a role looks whether the person is active before the
/// commit, and here the directory has not said otherwise yet.
pub fn who_leaves_loses_a_role_that_is_being_given_test() -> Nil {
  use connection <- database.with_db
  let store = rights.postgres(connection)
  let team = database.team_of_ann(store)
  let bob = database.fresh()
  let begun = process.new_subject()
  let given =
    database.start(fn() {
      use transaction <- pog.transaction(connection)
      let store = rights.in_transaction(transaction)
      let assert Ok(rights.Done) =
        database.change(store, "company", bob, Some(Operator), 0, "eve")
      let assert Ok(rights.Done) =
        database.change(store, team, bob, Some(Member), 0, "ann")
      let go = process.new_subject()
      process.send(begun, go)
      let assert Ok(Nil) = process.receive(go, 5000)
      Ok(Nil)
    })
  let assert Ok(go) = process.receive(begun, 5000)
  let gone = database.start(fn() { follow_all(connection, [#(bob, Gone)]) })
  assert process.receive(gone, 200) == Error(Nil)
  process.send(go, Nil)
  assert database.answer(given) == Ok(Nil)
  assert database.answer(gone) == [bob]
  assert rights.scopes(store, person: bob, action: rights.Use)
    == Ok(["personal/" <> bob, "company"])
  assert rights.review(store, person: bob)
    == Ok(rights.Review(False, False, False, []))
}

/// Of two who lose the role at once the second one is the last administrator.
pub fn of_all_administrators_at_once_one_stays_test() -> Nil {
  use connection <- database.with_db
  let store = rights.postgres(connection)
  let lead = Wants([Grant("company", Lead)])
  let #(bob, cid) = #(database.fresh(), database.fresh())
  let all = fn(said) { [#(bob, said), #(cid, said)] }
  assert follow_all(connection, all(lead)) == [bob, cid]
  assert follow_all(connection, all(Gone)) == [bob]
  assert follow_all(connection, all(Gone)) == []
  assert rights.require_administrator(store, person: cid) == Ok(Nil)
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
