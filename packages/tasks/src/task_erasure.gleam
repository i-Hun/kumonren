//// The third public file of the tasks module: the erasure of the content of
//// cards (ADR-0103).

import gleam/result
import pog
import storage
import tasks/erase/sql

/// Deletes a board with all its cards, attempts and plans.
pub fn board(
  tx: pog.Connection,
  board_id board_id: String,
) -> Result(Nil, storage.Failure) {
  sql.erase_board(tx, board_id) |> done
}

/// Deletes what checks and the judge kept of these conversations and turns.
pub fn evidence(
  tx: pog.Connection,
  session_ids session_ids: List(String),
  turn_ids turn_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.erase_evidence(tx, session_ids, turn_ids) |> done
}

/// Blanks the texts of these cards. The cards stay on their board.
pub fn blank(
  tx: pog.Connection,
  task_ids: List(String),
) -> Result(Nil, storage.Failure) {
  sql.blank_tasks(tx, task_ids) |> done
}

fn done(
  outcome: Result(value, pog.QueryError),
) -> Result(Nil, storage.Failure) {
  outcome |> result.replace(Nil) |> result.map_error(storage.failure)
}
