//// A stalled turn keeps its journal and claim key. Only a fresh claim can
//// continue it. The hub checks external receipts under the same two locks.

import audit
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sessions/ports
import sessions/store
import sessions/turn_progress/sql
import storage

pub type Policy {
  Policy(
    warn_seconds: Int,
    grace_seconds: Int,
    recoveries: Int,
    model_seconds: Int,
  )
}

pub type Safety {
  Recorded
  OutcomeUnknown
}

pub type Warning {
  Warning(step: String, reason: String)
}

/// Only database reads, never a request to the receiver.
type Review =
  fn(pog.Connection, String) -> Result(Safety, storage.Failure)

/// Only the first attempt at an RPC gets a window. Like `returned`, this
/// runs under both locks of the live claim, never across the network call.
pub fn dispatch(
  tx: pog.Connection,
  id: String,
  call: String,
  timeout_ms: Int,
) -> Result(Bool, storage.Failure) {
  use started <- result.map(
    sql.begin_dispatch(tx, id, call, { timeout_ms + 999 } / 1000)
    |> result.map_error(storage.failure),
  )
  started.rows != []
}

/// `seconds` protects what runs on after the call, such as a program that
/// computes before its next one.
pub fn returned(
  tx: pog.Connection,
  id: String,
  call: String,
  step: String,
  seconds: Int,
) -> Result(Nil, storage.Failure) {
  use ended <- result.try(
    sql.end_dispatch(tx, id, call) |> result.map_error(storage.failure),
  )
  use <- bool.guard(ended.rows == [], Ok(Nil))
  advance(tx, id, step, seconds)
}

/// A replay, poll or lease extension must not come here.
pub fn advance(
  tx: pog.Connection,
  id: String,
  step: String,
  seconds: Int,
) -> Result(Nil, storage.Failure) {
  checkpoint(tx, id, step, seconds, "", "", 0, 0, False)
}

/// Check the shared key space with session summaries in the progress write.
/// A conflict must roll the entire journal batch back.
pub fn journal(
  tx: pog.Connection,
  id: String,
  key: String,
  step: String,
  until_us: Int,
  local_us: Int,
  local_unknown: Bool,
) -> Result(Nil, storage.Failure) {
  checkpoint(tx, id, step, 0, key, "", until_us, local_us, local_unknown)
}

fn checkpoint(
  tx: pog.Connection,
  id: String,
  step: String,
  seconds: Int,
  key: String,
  at: String,
  until_us: Int,
  local_us: Int,
  local_unknown: Bool,
) -> Result(Nil, storage.Failure) {
  use changed <- result.try(
    sql.advance(
      tx,
      id,
      step,
      seconds,
      key,
      at,
      until_us,
      local_us,
      local_unknown,
    )
    |> result.map_error(storage.failure),
  )
  case changed.rows {
    [row] if row.warned -> record(tx, id, "turn.progressed", [])
    [_] -> Ok(Nil)
    [] if key != "" -> Error(storage.Constraint("summary_key"))
    _ -> Error(storage.Defect("missing progress turn"))
  }
}

pub fn warning(
  db: pog.Connection,
  id: String,
) -> Result(Option(Warning), storage.Failure) {
  use found <- result.map(
    sql.warning(db, id) |> result.map_error(storage.failure),
  )
  case found.rows {
    [row] ->
      Some(Warning(
        row.progress_step,
        option.unwrap(row.pause_reason, "no_progress"),
      ))
    _ -> None
  }
}

/// A single scan per pass. Never lock a session that is making progress just
/// to measure it, or keep locks across different turns.
pub fn scan(
  db: pog.Connection,
  policy: Policy,
  review: Review,
) -> Result(Nil, storage.Failure) {
  use due <- result.try(
    sql.due_turns(db, policy.warn_seconds)
    |> result.map_error(storage.failure),
  )
  use _, candidate <- list.try_fold(due.rows, Nil)
  check(db, candidate.turn_id, candidate.claim_number, policy, review)
}

/// The candidate can have progressed, stopped, ended, yielded or changed
/// hands while waiting. Do not rely on anything from the scan.
pub fn check(
  db: pog.Connection,
  id: String,
  claim: Int,
  policy: Policy,
  review: Review,
) -> Result(Nil, storage.Failure) {
  use tx <- storage.transaction(db, fn(failure) { failure })
  use locked <- result.try(
    store.lock_turn(tx, id)
    |> result.map_error(fn(error) {
      case error {
        ports.StoreUnavailable -> storage.Unavailable
        ports.StoreDefect(detail) -> storage.Defect(detail)
        ports.StoreRefused(_) -> storage.Defect("progress lock refused")
      }
    }),
  )
  use <- bool.guard(!locked, Ok(Nil))
  inspect(tx, id, claim, policy, review, True)
}

fn inspect(
  tx: pog.Connection,
  id: String,
  claim: Int,
  policy: Policy,
  review: Review,
  read_model: Bool,
) -> Result(Nil, storage.Failure) {
  use found <- result.try(
    sql.recheck(tx, policy.warn_seconds, policy.grace_seconds, id, claim)
    |> result.map_error(storage.failure),
  )
  case found.rows {
    [row] -> {
      // Streaming already writes numbered journal entries. Fold the most
      // recent one into the checkpoint here, not on every token or renewal.
      use model <- result.try(case read_model {
        True -> audit.latest_model(tx, id, row.since)
        False -> Ok(None)
      })
      case model {
        Some(#(kind, at)) -> {
          let #(step, seconds) = case kind {
            "usage.settled" | "usage.refused" -> #("answer", 0)
            _ -> #("model", policy.model_seconds)
          }
          use _ <- result.try(checkpoint(
            tx,
            id,
            step,
            seconds,
            "",
            at,
            0,
            0,
            False,
          ))
          inspect(tx, id, claim, policy, review, False)
        }
        None if row.eligible -> intervene(tx, id, claim, policy, review, row)
        None -> Ok(Nil)
      }
    }
    _ -> Ok(Nil)
  }
}

fn intervene(
  tx: pog.Connection,
  id: String,
  claim: Int,
  policy: Policy,
  review: Review,
  row: sql.RecheckRow,
) -> Result(Nil, storage.Failure) {
  let facts = [
    #("claim_number", audit.Number(claim)),
    #("step", audit.Code(row.progress_step)),
  ]
  case row.warned {
    False -> {
      use warned <- result.try(
        sql.warn(tx, id) |> result.map_error(storage.failure),
      )
      use <- bool.guard(warned.rows == [], Ok(Nil))
      record(tx, id, "turn.stalled", [
        #("reason", audit.Code("no_progress")),
        ..facts
      ])
    }
    True -> {
      use safety <- result.try(
        case row.local_unknown || row.progress_step == "model" {
          True -> Ok(OutcomeUnknown)
          False -> review(tx, id)
        },
      )
      let #(kind, reason) = case safety {
        OutcomeUnknown -> #("turn.paused", "outcome_unknown")
        Recorded if row.stall_recoveries >= policy.recoveries -> #(
          "turn.paused",
          "recovery_limit",
        )
        Recorded -> #("turn.recovering", "")
      }
      // The lease may have expired even under lock, during receipt lookup.
      use fenced <- result.try(
        sql.fence(tx, id, reason) |> result.map_error(storage.failure),
      )
      use <- bool.guard(fenced.rows == [], Ok(Nil))
      let fact = case reason {
        "" -> #("attempt", audit.Number(row.stall_recoveries + 1))
        _ -> #("reason", audit.Code(reason))
      }
      record(tx, id, kind, [fact, ..facts])
    }
  }
}

fn record(
  tx: pog.Connection,
  id: String,
  kind: String,
  facts: List(#(String, audit.Fact)),
) -> Result(Nil, storage.Failure) {
  audit.record(tx, audit.Event(id, kind, dict.from_list(facts)))
}
