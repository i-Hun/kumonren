//// What the agent says about the end of its card while its turn still runs.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import tasks
import tasks/postgres as shared
import tasks/thread/sql

/// Keeps the first reason the agent gives for this turn. Later declarations
/// succeed without changing it while this turn holds the live card claim.
/// Otherwise returns `False`.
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

/// A declaration for the bound running card survives expiry. Only a live
/// lease with no declaration gives `Some(False)`.
pub fn live_block(
  tx: pog.Connection,
  board board: String,
  session_id session_id: String,
  turn_id turn_id: String,
  starter starter: String,
) -> Result(Option(Bool), tasks.Refusal) {
  use rows <- result.try(
    shared.query(sql.live_block(tx, board, session_id, turn_id, starter))
    |> tasks.answered(fn(found) { found.rows }),
  )
  case rows {
    [] -> Ok(None)
    [row] -> Ok(Some(row.blocked))
    [_, _, ..] -> Error(tasks.StaleClaim)
  }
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
