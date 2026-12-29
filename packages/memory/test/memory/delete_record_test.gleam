import audit
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import memory
import memory/database
import memory/database/sql
import pog
import storage

pub fn a_deleted_text_is_in_no_table_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let store = memory.postgres(conn)
  let text = database.fresh("secret")
  let id = database.added(conn, ann, text)
  assert memory.delete(store, ann, None, record_id: id) == Ok(Nil)
  assert memory.records(store, person: ann) == Ok([])
  assert sql.count_text(conn, text)
    == Ok(pog.Returned(1, [sql.CountTextRow(0)]))
  assert memory.delete(store, ann, None, record_id: id)
    == Error(memory.NotFound)
}

pub fn deleting_the_original_keeps_the_team_copy_test() -> Nil {
  use conn <- database.with_db
  let team = database.team(conn)
  let #(ann, ben) = #(database.member(conn, team), database.member(conn, team))
  let store = memory.postgres(conn)
  let id = database.added(conn, ann, "kept")
  let copy = database.shared(conn, ann, id, team)
  assert memory.delete(store, ben, None, record_id: id)
    == Error(memory.NotFound)
  assert memory.delete(store, ben, Some(team.0), record_id: copy)
    == Error(memory.Denied)
  assert memory.delete(store, ann, None, record_id: id) == Ok(Nil)
  let assert Ok([record]) =
    memory.team_records(store, person: ben, team: team.0)
  assert record.origin == memory.Shared(author: ann, source_id: id)
  assert memory.delete(store, ann, Some(team.0), record_id: copy) == Ok(Nil)
  assert memory.team_records(store, person: ben, team: team.0) == Ok([])
}

pub fn every_change_is_in_the_action_log_without_text_test() -> Nil {
  use conn <- database.with_db
  let team = database.team(conn)
  let ann = database.member(conn, team)
  let store = memory.postgres(conn)
  let id = database.added(conn, ann, "classified words")
  let assert Ok(Nil) =
    memory.correct(store, ann, None, record_id: id, text: "classified again")
  // The same text again changes nothing and leaves no entry.
  let assert Ok(Nil) =
    memory.correct(store, ann, None, record_id: id, text: "classified again")
  let copy = database.shared(conn, ann, id, team)
  let assert Ok(Nil) = memory.delete(store, ann, None, record_id: id)
  let entries = entries_of(conn, ann)
  assert list.map(entries, fn(entry) { #(entry.name, entry.target) })
    == [
      #("memory.added", id),
      #("memory.corrected", id),
      #("memory.shared", copy),
      #("memory.deleted", id),
    ]
  assert list.all(entries, fn(entry) {
    !string.contains(string.inspect(dict.to_list(entry.facts)), "classified")
  })
}

fn entries_of(conn: pog.Connection, person: String) -> List(audit.Action) {
  let assert Ok(all) = all_after(conn, 0)
  list.filter(all, fn(action) {
    action.actor == audit.Person(person) && string.starts_with(action.name, "m")
  })
}

fn all_after(
  conn: pog.Connection,
  after: Int,
) -> Result(List(audit.Action), storage.Failure) {
  case audit.actions(conn, after:, limit: 1000) {
    Ok([]) -> Ok([])
    Ok(page) -> {
      let assert Ok(last) = list.last(page)
      case all_after(conn, last.id) {
        Ok(rest) ->
          Ok(list.append(list.map(page, fn(entry) { entry.action }), rest))
        Error(failure) -> Error(failure)
      }
    }
    Error(failure) -> Error(failure)
  }
}
