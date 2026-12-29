//// A poll or an answer must see every executor end committed before it.
//// Each side locks only its own session and turn, then the common split.

import delegation
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/webhook/report
import pog
import sessions
import storage
import webhooks

pub fn turns(
  database: pog.Connection,
  limit: Int,
  hooks: Option(webhooks.Settings),
) -> sessions.TurnStore {
  use transaction, session_id, turn_id, ending <- sessions.postgres_turns_telling(
    database,
    turns_per_person: limit,
    pending: fn(tx, turn) {
      use status <- result.map(check(tx, turn))
      status == Missing
    },
  )
  use Nil <- result.try(delegation.lock_executor_split(transaction, session_id))
  case hooks {
    None -> Ok(Nil)
    Some(_) -> report.ended(transaction, session_id, turn_id, ending)
  }
}

pub type Status {
  NoCalls
  Current
  Missing
}

/// Check receipts in a fresh snapshot after waiting for any executor that
/// won the lock. A later end waits for this decision to commit instead.
pub fn check(
  transaction: pog.Connection,
  turn_id: String,
) -> Result(Status, storage.Failure) {
  use parts <- result.try(delegation.lock_background(transaction, turn_id))
  case parts {
    [] -> Ok(NoCalls)
    _ -> {
      use missing <- result.map(sessions.missing_executor_result(
        transaction,
        turn_id,
        parts,
      ))
      case missing {
        True -> Missing
        False -> Current
      }
    }
  }
}
