import gleam/list
import memory
import memory/db

pub fn sharing_twice_gives_one_copy_test() -> Nil {
  use conn <- db.with_db
  let team = db.team(conn)
  let ann = db.member(conn, team)
  let store = memory.postgres(conn)
  let id = db.added(conn, ann, "once")
  let share = fn() {
    memory.share(
      store,
      person: ann,
      record_id: id,
      team: team.0,
      copy_id: db.fresh("m"),
    )
  }
  let answers = db.at_once(list.repeat(share, 5))
  let assert Ok([copy]) = memory.team_records(store, person: ann, team: team.0)
  assert list.count(answers, fn(answer) {
      answer == Ok(memory.Copy(copy.record_id, memory.Applied))
    })
    == 1
  assert list.count(answers, fn(answer) {
      answer == Ok(memory.Copy(copy.record_id, memory.Repeated))
    })
    == 4
}

pub fn only_an_own_record_goes_into_an_own_team_test() -> Nil {
  use conn <- db.with_db
  let team = db.team(conn)
  let other = db.team(conn)
  let #(ann, ben) = #(db.member(conn, team), db.member(conn, team))
  let store = memory.postgres(conn)
  let id = db.added(conn, ann, "of ann")
  let share = fn(person, record_id, team) {
    memory.share(store, person:, record_id:, team:, copy_id: db.fresh("m"))
  }
  let gone = Error(memory.NotFound)
  assert share(ben, id, team.0) == gone
  assert share(ann, id, other.0) == gone
  assert share(ann, db.fresh("m"), team.0) == gone
  assert memory.team_records(store, person: ben, team: team.0) == Ok([])
  // A team copy is nobody's personal record, so it cannot be shared on.
  let copy = db.shared(conn, ann, id, team)
  assert share(ann, copy, team.0) == gone
}
