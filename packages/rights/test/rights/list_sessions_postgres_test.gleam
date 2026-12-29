//// Which conversations a person has, on a real PostgreSQL.

import gleam/list
import gleam/option.{None, Some}
import rights
import rights/database

pub fn a_person_sees_only_their_own_rows_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let assert "team/" <> team = database.team_of_ann(store)
  // People of their own: the tests share the database.
  let #(bob, cid, name) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  let #(mine, of_team, theirs) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  let open = fn(person, new_id) {
    let assert Ok(_) = rights.open_session(store, person:, name:, new_id:)
    Nil
  }
  open(bob, mine)
  open(cid, theirs)
  let assert Ok(_) =
    rights.open_team_session(store, person: bob, team:, name:, new_id: of_team)
  let assert Ok(rows) = rights.sessions_of_person(database, bob)
  assert list.length(rows) == 2
  assert list.contains(rows, #(mine, name, None))
  // No role is asked for: bob never belonged to the team.
  assert list.contains(rows, #(of_team, name, Some("team/" <> team)))
  assert rights.sessions_of_person(database, cid) == Ok([#(theirs, name, None)])
  assert rights.sessions_of_person(database, database.fresh()) == Ok([])
  let assert Ok(all) = rights.sessions_of_all(database)
  assert list.contains(all, #(bob, #(mine, name, None)))
  assert list.contains(all, #(bob, #(of_team, name, Some("team/" <> team))))
  assert list.contains(all, #(cid, #(theirs, name, None)))
}
