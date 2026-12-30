//// The loop adapter locks triggers in the reservation transaction.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import triggers/loop_budget/sql

pub type Budget {
  Budget(
    trigger_id: String,
    slot: Int,
    spend_micro: Int,
    blocked: Bool,
    active: Bool,
  )
}

/// Only the exact automated openings can find their budgets.
pub fn lock(
  transaction: pog.Connection,
  openings: List(#(String, Int)),
) -> Result(List(Budget), storage.Failure) {
  case openings {
    [] -> Ok([])
    [_, ..] -> {
      let #(sessions, sequences) = list.unzip(openings)
      use found <- result.try(
        sql.lock_runs(transaction, sessions, sequences)
        |> result.map_error(storage.failure),
      )
      list.try_fold(found.rows, [], fn(budgets, row) {
        use current <- result.map(read(transaction, row.trigger_id, row.slot))
        case current {
          Some(budget) -> [budget, ..budgets]
          // Session erasure can remove the loop while the lock is waiting.
          None -> budgets
        }
      })
    }
  }
}

fn read(
  transaction: pog.Connection,
  trigger_id: String,
  slot: Int,
) -> Result(Option(Budget), storage.Failure) {
  use found <- result.try(
    sql.read_budget(transaction, trigger_id, slot)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [row] ->
      Ok(
        Some(Budget(
          trigger_id,
          slot,
          row.spend_micro,
          row.loop_spend_blocked,
          row.active,
        )),
      )
    [] -> Ok(None)
    _ -> Error(storage.Defect("expected at most one budget for the loop run"))
  }
}

pub fn block(
  transaction: pog.Connection,
  budget: Budget,
) -> Result(Nil, storage.Failure) {
  sql.block_spend(transaction, budget.trigger_id, budget.slot)
  |> result.map_error(storage.failure)
  |> result.replace(Nil)
}
