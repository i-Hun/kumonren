//// Explicit runs use the normal inbox, but have their own request namespace.

import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import triggers/domain
import triggers/manage/postgres as manage
import triggers/manual/sql

pub type Refusal {
  UnknownSchedule
  PausedSchedule
  NeedsEvent
  BoundedLoop
  NotStored(storage.Failure)
}

pub type Target {
  UnknownRun
  NotAdmitted
  Admitted(session: String, sequence: Int)
}

pub fn available(trigger: manage.Stored) -> Bool {
  !trigger.paused
  && domain.checked_by(trigger.plan) == None
  && trigger.loop_status == None
}

pub fn owned(
  database: pog.Connection,
  person: String,
  id: String,
) -> Result(Option(manage.Stored), storage.Failure) {
  use <- bool.guard(id == "", Ok(None))
  use found <- result.map(manage.list(database, person, id, ""))
  list.first(found) |> option.from_result
}

/// Returns the run ID and whether this request enqueued it. A retry of an
/// admitted request remains a retry even if its schedule has since paused.
pub fn enqueue(
  database: pog.Connection,
  person: String,
  id: String,
  key: String,
) -> Result(#(String, Bool), Refusal) {
  let digest = crypto.hash(crypto.Sha256, <<key:utf8>>)
  use tx <- storage.transaction(database, NotStored)
  use locked <- result.try(sql.lock_schedule(tx, id, person) |> stored)
  case locked.rows {
    [] -> Error(UnknownSchedule)
    [schedule, ..] -> {
      use known <- result.try(sql.find_request(tx, id, digest) |> stored)
      case known.rows {
        [row, ..] -> Ok(#(int.to_string(row.slot), False))
        [] if schedule.is_loop -> Error(BoundedLoop)
        [] if schedule.needs_event -> Error(NeedsEvent)
        [] if schedule.paused -> Error(PausedSchedule)
        [] -> {
          use queued <- result.try(sql.enqueue(tx, id, digest) |> stored)
          case queued.rows {
            [row] -> Ok(#(int.to_string(row.slot), True))
            _ -> Error(NotStored(storage.Defect("expected one manual run")))
          }
        }
      }
    }
  }
}

pub fn target(
  database: pog.Connection,
  person: String,
  id: String,
  run: String,
) -> Result(Target, storage.Failure) {
  case int.parse(run) {
    Ok(slot) if slot >= -9_223_372_036_854_775_808 && slot < 0 -> {
      use <- bool.guard(run != int.to_string(slot), Ok(UnknownRun))
      use found <- result.map(
        sql.target(database, id, person, slot)
        |> result.map_error(storage.failure),
      )
      case found.rows {
        [sql.TargetRow(Some(session), Some(sequence)), ..] ->
          Admitted(session, sequence)
        [_, ..] -> NotAdmitted
        [] -> UnknownRun
      }
    }
    _ -> Ok(UnknownRun)
  }
}

pub fn admit(
  transaction: pog.Connection,
  id: String,
  slot: Int,
  session: String,
  sequence: Int,
  fresh fresh: Bool,
) -> Result(Bool, storage.Failure) {
  // A replay not bound in its first transaction cannot prove this was our input.
  use <- bool.guard(!fresh, Ok(False))
  use admitted <- result.map(
    sql.admit(transaction, id, slot, session, sequence)
    |> result.map_error(storage.failure),
  )
  admitted.count > 0
}

fn stored(query: Result(a, pog.QueryError)) -> Result(a, Refusal) {
  result.map_error(query, fn(error) { NotStored(storage.failure(error)) })
}
