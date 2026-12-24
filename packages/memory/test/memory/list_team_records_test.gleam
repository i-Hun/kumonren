import gleam/option.{None, Some}
import memory
import memory/db

pub fn a_personal_record_is_not_seen_by_the_team_until_shared_test() -> Nil {
  use conn <- db.with_db
  let team = db.team(conn)
  let #(ann, ben) = #(db.member(conn, team), db.member(conn, team))
  let store = memory.postgres(conn)
  let id = db.added(conn, ann, "for the team")
  let seen = fn() { memory.team_records(store, person: ben, team: team.0) }
  assert seen() == Ok([])
  let copy = db.shared(conn, ann, id, team)
  let assert Ok([record]) = seen()
  assert record.record_id == copy
  assert record.owner == memory.Team(team.0)
  assert record.origin == memory.Shared(author: ann, source_id: id)
}

pub fn a_removed_member_loses_the_team_at_the_next_call_test() -> Nil {
  use conn <- db.with_db
  let team = db.team(conn)
  let ann = db.member(conn, team)
  let store = memory.postgres(conn)
  let id = db.added(conn, ann, "for the team")
  let copy = db.shared(conn, ann, id, team)
  let assert Ok([_]) = memory.team_records(store, person: ann, team: team.0)
  db.role(conn, team, ann, None, 1)
  let gone = Error(memory.NotFound)
  assert memory.team_records(store, person: ann, team: team.0) == gone
  assert memory.correct(store, ann, Some(team.0), record_id: copy, text: "x")
    == Error(memory.NotFound)
  assert memory.delete(store, ann, Some(team.0), record_id: copy)
    == Error(memory.NotFound)
  // What is their own stays.
  let assert Ok([_]) = memory.records(store, person: ann)
  Nil
}

pub fn an_outsider_and_an_administrator_outside_see_nothing_test() -> Nil {
  use conn <- db.with_db
  let team = db.team(conn)
  let store = memory.postgres(conn)
  let outsider = db.someone(conn)
  let gone = Error(memory.NotFound)
  assert memory.team_records(store, person: outsider, team: team.0) == gone
  let admin = db.administrator(conn)
  assert memory.team_records(store, person: admin, team: team.0) == gone
  db.dismiss(conn, admin)
  assert memory.team_records(store, person: outsider, team: "no-such-team")
    == gone
  assert memory.team_records(store, person: outsider, team: "Not A Team")
    == gone
}
