//// The third public file of the tasks module: the erasure of the content of
//// cards.

import gleam/list
import gleam/result
import pog
import storage
import tasks/erase/sql

/// Include addresses left behind by edits and deletions.
pub fn copy_sessions(
  db: pog.Connection,
  author: String,
) -> Result(List(String), storage.Failure) {
  use found <- result.map(
    sql.copy_sessions(db, author) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { row.session_id })
}

/// Lock against an opening that is about to copy the discussion. Return the
/// actual addresses so the caller can roll back if a new session appeared.
pub fn comments(
  tx: pog.Connection,
  author: String,
) -> Result(List(#(String, Int)), storage.Failure) {
  use Nil <- result.try(sql.lock_discussions(tx, author) |> done)
  use found <- result.map(
    sql.erase_comments(tx, author) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { #(row.session_id, row.sequence) })
}

/// Deletes a board with all its cards, attempts and plans.
pub fn board(
  transaction: pog.Connection,
  board_id board_id: String,
) -> Result(Nil, storage.Failure) {
  sql.erase_board(transaction, board_id) |> done
}

/// Deletes what checks and the judge kept of these conversations and turns.
pub fn evidence(
  transaction: pog.Connection,
  session_ids session_ids: List(String),
  turn_ids turn_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.erase_evidence(transaction, session_ids, turn_ids) |> done
}

/// The conversations in which the agent worked on these cards for this person.
pub fn own_runs(
  database: pog.Connection,
  task_ids: List(String),
  person: String,
) -> Result(List(String), storage.Failure) {
  use found <- result.map(
    sql.own_runs(database, task_ids, person)
    |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { row.session_id })
}

/// Blanks the texts of these cards. The cards stay on their board.
pub fn blank(
  transaction: pog.Connection,
  task_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.blank_tasks(transaction, task_ids) |> done
}

fn done(
  outcome: Result(value, pog.QueryError),
) -> Result(Nil, storage.Failure) {
  outcome |> result.replace(Nil) |> result.map_error(storage.failure)
}
