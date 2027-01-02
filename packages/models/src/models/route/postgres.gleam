//// Refused sends, cooldowns, parked turns and skipped routes.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import models/route/sql
import pog
import storage

/// When a quota may be used again, and how far away that is.
pub type Reset {
  Reset(at: String, left_ms: Int)
}

pub type Skip {
  Skip(
    request_id: String,
    route: String,
    position: Int,
    reason: String,
    until: String,
  )
}

pub fn mark_refused(
  db: pog.Connection,
  request_id: String,
) -> Result(Nil, storage.Failure) {
  done(sql.mark_refused(db, request_id))
}

pub fn is_refused(
  db: pog.Connection,
  request_id: String,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(query(sql.is_refused(db, request_id)))
  found.rows != []
}

/// Whether the request has a skipped route or one of the sends was refused.
pub fn touched(
  db: pog.Connection,
  request_id: String,
  send_ids: List(String),
) -> Result(Bool, storage.Failure) {
  use found <- result.try(query(sql.touched(db, request_id, send_ids)))
  case found.rows {
    [row] -> Ok(row.touched)
    _ -> Error(storage.Defect("no answer on a touched request"))
  }
}

pub fn cool(
  db: pog.Connection,
  quota: String,
  for_ms: Int,
) -> Result(Nil, storage.Failure) {
  done(sql.cool(db, quota, for_ms))
}

pub fn cooling(
  db: pog.Connection,
  quotas: List(String),
) -> Result(Option(Reset), storage.Failure) {
  use found <- result.map(query(sql.cooling(db, quotas)))
  case found.rows {
    [row, ..] -> Some(Reset(row.until_at, row.left_ms))
    [] -> None
  }
}

pub fn cooled(
  db: pog.Connection,
  quotas: List(String),
) -> Result(Bool, storage.Failure) {
  use found <- result.map(query(sql.cooled(db, quotas)))
  case found.rows {
    [row, ..] -> row.cooled
    [] -> False
  }
}

/// The keys that `cooled` holds for, the earliest reset first.
pub fn soonest(
  db: pog.Connection,
  quotas: List(String),
) -> Result(List(String), storage.Failure) {
  use found <- result.map(query(sql.soonest(db, quotas)))
  list.map(found.rows, fn(row) { row.quota })
}

pub fn warmed(
  db: pog.Connection,
  quotas: List(String),
) -> Result(Nil, storage.Failure) {
  done(sql.warmed(db, quotas))
}

/// How many times the turn has been parked since its last answer.
pub fn park(
  db: pog.Connection,
  turn_id: String,
  for_ms: Int,
) -> Result(Int, storage.Failure) {
  use found <- result.try(query(sql.park(db, turn_id, for_ms)))
  case found.rows {
    [row, ..] -> Ok(row.resumes)
    [] -> Error(storage.Defect("no parked turn"))
  }
}

pub fn parked(
  db: pog.Connection,
  turn_id: String,
) -> Result(Option(String), storage.Failure) {
  use found <- result.map(query(sql.parked(db, turn_id)))
  case found.rows {
    [row, ..] -> Some(row.until_at)
    [] -> None
  }
}

/// The turn has no money for its next request. It looks again after the pause of
/// this look, in seconds, and when a day or a limit changes.
pub fn park_for_money(
  db: pog.Connection,
  turn_id: String,
  pauses: List(Int),
) -> Result(Nil, storage.Failure) {
  done(sql.park_for_money(db, turn_id, pauses))
}

/// When the first of these turns looks for money again, none when no one waits.
pub fn money_wait(
  db: pog.Connection,
  turn_ids: List(String),
) -> Result(Option(String), storage.Failure) {
  use found <- result.map(query(sql.money_wait(db, turn_ids)))
  case found.rows {
    [row, ..] -> Some(row.until_at)
    [] -> None
  }
}

/// The turns that no longer wait for money, because a limit changed.
pub fn end_money_waits(
  db: pog.Connection,
) -> Result(List(String), storage.Failure) {
  use found <- result.map(query(sql.end_money_waits(db)))
  list.map(found.rows, fn(row) { row.turn_id })
}

pub fn unpark(
  db: pog.Connection,
  turn_id: String,
) -> Result(Nil, storage.Failure) {
  done(sql.unpark(db, turn_id))
}

pub fn skip(db: pog.Connection, skip: Skip) -> Result(Nil, storage.Failure) {
  done(sql.skip(
    db,
    skip.request_id,
    skip.route,
    skip.position,
    skip.reason,
    skip.until,
  ))
}

pub fn skips(
  db: pog.Connection,
  request_ids: List(String),
) -> Result(List(Skip), storage.Failure) {
  use found <- result.map(query(sql.read_skips(db, request_ids)))
  list.map(found.rows, fn(row) {
    Skip(row.request_id, row.route, row.position, row.reason, row.until_at)
  })
}

/// Forgets the refused sends and the skipped routes of this age. Returns how
/// many went.
pub fn forget_marks(
  db: pog.Connection,
  older_than_seconds seconds: Int,
) -> Result(Int, storage.Failure) {
  use found <- result.try(query(sql.forget_marks(db, seconds)))
  case found.rows {
    [row] -> Ok(row.forgotten)
    _ -> Error(storage.Defect("no count of forgotten marks"))
  }
}

fn query(outcome: Result(a, pog.QueryError)) -> Result(a, storage.Failure) {
  result.map_error(outcome, storage.failure)
}

fn done(outcome: Result(a, pog.QueryError)) -> Result(Nil, storage.Failure) {
  query(outcome) |> result.replace(Nil)
}
