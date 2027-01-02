//// Conversations and their people on a real PostgreSQL. `DATABASE_URL` must
//// point at a disposable database with every migration applied.

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import pog
import rights
import rights/database
import rights/database/sql

fn open(
  store: rights.Store,
  person: String,
  name: String,
  new_id: String,
) -> Result(String, rights.Refusal) {
  rights.open_session(store, person:, name:, new_id:)
}

fn find(
  store: rights.Store,
  person: String,
  name: String,
) -> Result(String, rights.Refusal) {
  rights.find_session(store, person:, name:)
}

pub fn two_people_use_one_name_for_two_conversations_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let #(name, a, b) = #(database.fresh(), database.fresh(), database.fresh())
  assert open(store, "ann", name, a) == Ok(a)
  // Bob gets the answer of a name that nobody uses.
  assert find(store, "bob", name) == Error(rights.NotFound)
  assert open(store, "bob", name, b) == Ok(b)
  assert #(find(store, "ann", name), find(store, "bob", name))
    == #(Ok(a), Ok(b))
  assert rights.session_owner(store, session_id: a) == Ok("ann")
  assert rights.session_owner(store, session_id: b) == Ok("bob")
  assert rights.session_owner(store, session_id: name) == Error(rights.NotFound)
  assert rights.session_name(database, session_id: b) == Ok(Some(name))
  assert rights.session_name(database, session_id: name) == Ok(None)
}

pub fn a_person_goes_on_under_the_same_name_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let #(name, first) = #(database.fresh(), database.fresh())
  assert open(store, "ann", name, first) == Ok(first)
  assert open(store, "ann", name, database.fresh()) == Ok(first)
}

pub fn an_id_is_never_given_to_a_second_person_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let id = database.fresh()
  assert open(store, "ann", id, id) == Ok(id)
  assert open(store, "bob", database.fresh(), id) == Error(rights.NotFound)
  assert rights.session_owner(store, session_id: id) == Ok("ann")
}

pub fn first_messages_at_once_start_one_conversation_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let name = database.fresh()
  let ids = list.map(list.repeat(Nil, 10), fn(_) { database.fresh() })
  let answers =
    database.at_once(
      list.map(ids, fn(id) { fn() { open(store, "ann", name, id) } }),
    )
  let assert [Ok(id)] = list.unique(answers)
  assert list.contains(ids, id)
  assert find(store, "ann", name) == Ok(id)
}

pub fn no_role_opens_a_conversation_of_another_person_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let name = database.fresh()
  let assert Ok(_) =
    database.change(store, team, "bob", Some(rights.Member), 0, "ann")
  let assert Ok(_) = open(store, "bob", name, database.fresh())
  assert find(store, "ann", name) == Error(rights.NotFound)
  assert find(store, "eve", name) == Error(rights.NotFound)
}

pub fn a_conversation_keeps_its_person_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let #(name, id) = #(database.fresh(), database.fresh())
  let assert Ok(_) = open(store, "ann", name, id)
  let assert Error(pog.PostgresqlError(..)) = sql.change_owner(database, id)
  let assert Error(pog.PostgresqlError(..)) = sql.delete_session(database, id)
  assert rights.session_owner(store, session_id: id) == Ok("ann")
}

pub fn a_team_conversation_is_apart_from_the_personal_one_and_other_teams_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let assert "team/" <> first = database.team_of_ann(store)
  let second = database.fresh()
  let assert Ok(rights.Done) =
    rights.create_team(store, team: second, person: "eve")
  let #(name, mine, a, b) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  assert open(store, "ann", name, mine) == Ok(mine)
  assert rights.find_team_session(store, person: "ann", team: first, name:)
    == Error(rights.NotFound)
  let open_in = fn(team, id) {
    rights.open_team_session(store, person: "ann", team:, name:, new_id: id)
  }
  assert open_in(first, a) == Ok(a)
  assert open_in(second, b) == Ok(b)
  assert open_in(first, database.fresh()) == Ok(a)
  let other = database.fresh()
  let assert Ok(_) =
    rights.open_team_session(
      store,
      person: "ann",
      team: first,
      name: other,
      new_id: database.fresh(),
    )
  assert rights.named_team_sessions(database, "team/" <> first, [name, name])
    == Ok([#("ann", name, a)])
  assert find(store, "ann", name) == Ok(mine)
  assert rights.find_team_session(store, person: "ann", team: second, name:)
    == Ok(b)
  // The same name of another person is another conversation.
  assert rights.find_team_session(store, person: "bob", team: first, name:)
    == Error(rights.NotFound)
  assert rights.session_owner(store, session_id: a) == Ok("ann")
}

fn right(
  store: rights.Store,
  session_id: String,
) -> Result(rights.SessionRight, rights.Refusal) {
  rights.session_right(store, session_id:, otherwise: "local")
}

/// The same answer as `session_owner` and `scopes`, from one statement.
pub fn the_right_of_a_session_follows_the_role_of_its_person_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  let assert "team/" <> name = team
  let member = database.fresh()
  let #(mine, ours) = #(database.fresh(), database.fresh())
  let own = "personal/" <> member
  assert open(store, member, mine, mine) == Ok(mine)
  let assert Ok(_) =
    rights.open_team_session(
      store,
      person: member,
      team: name,
      name: ours,
      new_id: ours,
    )
  assert right(store, mine)
    == Ok(rights.SessionRight(member, None, [own, "company"]))
  assert right(store, ours)
    == Ok(rights.SessionRight(member, Some(team), [own, "company"]))

  let other_name = database.fresh()
  let other = "team/" <> other_name
  let assert Ok(rights.Done) =
    rights.create_team(store, team: other_name, person: "eve")
  let assert Ok(_) =
    database.change(store, other, member, Some(rights.Lead), 0, "eve")
  let assert Ok(_) =
    database.change(store, team, member, Some(rights.Member), 0, "ann")
  let teams = list.sort([team, other], string.compare)
  assert right(store, ours)
    == Ok(rights.SessionRight(member, Some(team), [own, "company", ..teams]))
  let assert Ok(_) = database.change(store, team, member, None, 1, "ann")
  assert right(store, ours)
    == Ok(rights.SessionRight(member, Some(team), [own, "company", other]))
}

pub fn a_session_that_nobody_started_belongs_to_the_given_person_test() -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let team = database.team_of_ann(store)
  assert rights.session_right(
      store,
      session_id: database.fresh(),
      otherwise: "nobody",
    )
    == Ok(rights.SessionRight("nobody", None, ["personal/nobody", "company"]))
  let assert Ok(rights.SessionRight(person: "ann", team: None, scopes:)) =
    rights.session_right(store, session_id: database.fresh(), otherwise: "ann")
  assert rights.scopes(store, person: "ann", action: rights.Use) == Ok(scopes)
  assert list.contains(scopes, team)
}
