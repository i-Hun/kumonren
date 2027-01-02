import gleam/list
import gleam/option.{None, Some}
import rights.{Done, Member as AsMember}
import rights/database
import team_members.{Member, NotFound}

pub fn a_member_sees_who_is_and_who_was_in_the_team_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let scope = database.team_of_ann(store)
  let assert "team/" <> team = scope
  let change = fn(member, role, seen) {
    let assert Ok(Done) =
      database.change(store, scope, member, role, seen, "ann")
    Nil
  }
  change("bob", Some(AsMember), 0)
  change("carl", Some(AsMember), 0)
  change("carl", None, 1)
  use reader <- list.each(["ann", "bob"])
  assert team_members.read(database, team:, reader:)
    == Ok([Member("ann", True), Member("bob", True), Member("carl", False)])
}

/// An administrator who is not in the team, somebody who left it and a
/// stranger.
pub fn nobody_outside_a_team_learns_who_is_in_it_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let scope = database.team_of_ann(store)
  let assert "team/" <> team = scope
  let assert Ok(Done) =
    database.change(store, scope, "carl", Some(AsMember), 0, "ann")
  let assert Ok(Done) = database.change(store, scope, "carl", None, 1, "ann")
  list.each(["eve", "carl", "dan"], fn(reader) {
    assert team_members.read(database, team:, reader:) == Error(NotFound)
  })
  // `company` is no team, though everybody may use it.
  list.each(["", "../company", "never-created"], fn(team) {
    assert team_members.read(database, team:, reader: "ann") == Error(NotFound)
  })
}
