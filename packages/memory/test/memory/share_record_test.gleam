import gleam/list
import memory
import memory/database

pub fn sharing_twice_gives_one_copy_test() -> Nil {
  use conn <- database.with_db
  let team = database.team(conn)
  let ann = database.member(conn, team)
  let store = memory.postgres(conn)
  let id = database.added(conn, ann, "once")
  let share = fn() {
    memory.share(
      store,
      person: ann,
      record_id: id,
      team: team.0,
      copy_id: database.fresh("m"),
    )
  }
  let answers = database.at_once(list.repeat(share, 5))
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
  use conn <- database.with_db
  let team = database.team(conn)
  let other = database.team(conn)
  let #(ann, ben) = #(database.member(conn, team), database.member(conn, team))
  let store = memory.postgres(conn)
  let id = database.added(conn, ann, "of ann")
  let share = fn(person, record_id, team) {
    memory.share(
      store,
      person:,
      record_id:,
      team:,
      copy_id: database.fresh("m"),
    )
  }
  let gone = Error(memory.NotFound)
  assert share(ben, id, team.0) == gone
  assert share(ann, id, other.0) == gone
  assert share(ann, database.fresh("m"), team.0) == gone
  assert memory.team_records(store, person: ben, team: team.0) == Ok([])
  // A team copy is nobody's personal record, so it cannot be shared on.
  let copy = database.shared(conn, ann, id, team)
  assert share(ann, copy, team.0) == gone
}
