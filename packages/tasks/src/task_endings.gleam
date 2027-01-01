//// What the agent says about the end of its card while its turn still runs.

import gleam/list
import gleam/option.{type Option}
import pog
import tasks
import tasks/postgres as shared
import tasks/thread/sql

/// Keeps that the agent cannot finish the card in this turn. The later of two
/// reasons holds. `False` when the card has moved on to another attempt.
pub fn declare_blocked(
  tx: pog.Connection,
  board board: String,
  task task: String,
  claim_no claim_no: Int,
  turn_id turn_id: String,
  reason reason: String,
) -> Result(Bool, tasks.Refusal) {
  shared.query(sql.declare_block(tx, board, task, claim_no, turn_id, reason))
  |> tasks.answered(fn(saved) { saved.rows != [] })
}

/// The reason that the agent gave in this turn.
pub fn declared_block(
  db: pog.Connection,
  board board: String,
  task task: String,
  turn_id turn_id: String,
) -> Result(Option(String), tasks.Refusal) {
  shared.query(sql.declared_block(db, board, task, turn_id))
  |> tasks.answered(fn(found) {
    list.first(found.rows)
    |> option.from_result
    |> option.map(fn(row) { row.reason })
  })
}
