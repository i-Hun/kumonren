import gleam/option.{None, Some}
import memory
import memory/database
import rights

pub fn a_correction_leaves_the_team_copy_as_it_was_test() -> Nil {
  use conn <- database.with_db
  let team = database.team(conn)
  let ann = database.member(conn, team)
  let store = memory.postgres(conn)
  let id = database.added(conn, ann, "old")
  let _ = database.shared(conn, ann, id, team)
  assert memory.correct(store, ann, None, record_id: id, text: "new") == Ok(Nil)
  let assert Ok([own]) = memory.records(store, person: ann)
  let assert Ok([copy]) = memory.team_records(store, person: ann, team: team.0)
  assert #(own.text, copy.text) == #("new", "old")
  assert memory.correct(store, ann, None, record_id: id, text: " ")
    == Error(memory.Invalid("text"))
}

pub fn another_person_cannot_correct_even_with_the_id_test() -> Nil {
  use conn <- database.with_db
  let team = database.team(conn)
  let #(ann, ben) = #(database.member(conn, team), database.member(conn, team))
  let store = memory.postgres(conn)
  let id = database.added(conn, ann, "of ann")
  let gone = Error(memory.NotFound)
  assert memory.correct(store, ben, None, record_id: id, text: "x") == gone
  // A personal record has no team path, not even for its owner.
  assert memory.correct(store, ann, Some(team.0), record_id: id, text: "x")
    == gone
  assert memory.correct(store, ben, Some(team.0), record_id: id, text: "x")
    == gone
  let assert Ok([record]) = memory.records(store, person: ann)
  assert record.text == "of ann"
}

pub fn a_team_record_is_corrected_by_its_sharer_or_a_lead_test() -> Nil {
  use conn <- database.with_db
  let team = database.team(conn)
  let #(ann, ben) = #(database.member(conn, team), database.member(conn, team))
  let lead = database.someone(conn)
  database.role(conn, team, lead, Some(rights.Lead), 0)
  let store = memory.postgres(conn)
  let copy = database.shared(conn, ann, database.added(conn, ann, "v1"), team)
  let correct = fn(person, text) {
    memory.correct(store, person, Some(team.0), record_id: copy, text:)
  }
  assert correct(ben, "of ben") == Error(memory.Denied)
  assert correct(ann, "v2") == Ok(Nil)
  assert correct(lead, "v3") == Ok(Nil)
  let assert Ok([record]) =
    memory.team_records(store, person: ben, team: team.0)
  assert record.text == "v3"
  // An administrator manages the team, so as a member they may too.
  let admin = database.administrator(conn)
  database.role(conn, team, admin, Some(rights.Member), 0)
  assert correct(admin, "v4") == Ok(Nil)
  database.dismiss(conn, admin)
  // The team path of the copy is not a personal one.
  assert memory.correct(store, ann, None, record_id: copy, text: "x")
    == Error(memory.NotFound)
}
