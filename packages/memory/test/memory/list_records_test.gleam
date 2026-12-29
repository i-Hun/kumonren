import audit
import gleam/list
import gleam/option.{None, Some}
import memory
import memory/database
import people
import rights

/// The list is also the export of a person: everything of their own.
pub fn the_list_has_every_own_record_and_nobody_elses_test() -> Nil {
  use conn <- database.with_db
  let team = database.team(conn)
  let #(ann, ben) = #(database.member(conn, team), database.member(conn, team))
  let first = database.added(conn, ann, "first")
  let second = database.added(conn, ann, "second")
  let _ = database.added(conn, ben, "of ben")
  let _ = database.shared(conn, ann, first, team)
  let assert Ok(records) = memory.records(memory.postgres(conn), person: ann)
  assert list.map(records, fn(record) {
      #(record.record_id, record.text, record.origin)
    })
    == [
      #(first, "first", memory.Written(ann)),
      #(second, "second", memory.Written(ann)),
    ]
}

pub fn a_person_who_was_shut_out_reads_and_changes_nothing_test() -> Nil {
  use conn <- database.with_db
  let team = database.team(conn)
  let ann = database.member(conn, team)
  let id = database.added(conn, ann, "mine")
  let copy = database.shared(conn, ann, id, team)
  let assert Ok(Nil) =
    people.disable(
      people.postgres(conn),
      person_id: ann,
      by: audit.Installation,
    )
  let assert Ok(Nil) =
    rights.remove_person(rights.postgres(conn), member: ann, by: "installation")
  let store = memory.postgres(conn)
  let gone = Error(memory.NotFound)
  assert memory.records(store, person: ann) == gone
  assert memory.team_records(store, person: ann, team: team.0) == gone
  assert memory.add(
      store,
      person: ann,
      record_id: database.fresh("m"),
      text: "x",
    )
    == Error(memory.NotFound)
  assert memory.correct(store, ann, None, record_id: id, text: "x")
    == Error(memory.NotFound)
  assert memory.correct(store, ann, Some(team.0), record_id: copy, text: "x")
    == Error(memory.NotFound)
  assert memory.delete(store, ann, None, record_id: id)
    == Error(memory.NotFound)
  assert memory.share(
      store,
      person: ann,
      record_id: id,
      team: team.0,
      copy_id: database.fresh("m"),
    )
    == Error(memory.NotFound)
}
