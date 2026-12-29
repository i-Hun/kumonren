//// The session and task identify the assignment. Turn ids never move between
//// assignments, and previous turns remain attributable after a continuation.

import delegation/domain
import delegation/sql
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage

/// Only the held replay can name its pre-migration blocking call. The task
/// and session ids of its executors stay the same.
pub fn bind_legacy(
  database: pog.Connection,
  lead_turn_id: String,
  call_id: String,
  digest: String,
) -> Result(Nil, storage.Failure) {
  storage.write(database, sql.bind_legacy(_, lead_turn_id, call_id, digest))
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub fn executor(
  db: pog.Connection,
  handle: String,
  lead: String,
) -> Result(Option(String), storage.Failure) {
  use rows <- result.map(
    sql.find_executor(db, handle, lead) |> result.map_error(storage.failure),
  )
  list.first(rows.rows)
  |> result.map(fn(row) { row.session_id })
  |> option.from_result
}

pub fn ids(
  db: pog.Connection,
  session: String,
) -> Result(#(String, String), storage.Failure) {
  use found <- result.map(
    sql.executor_ids(db, session) |> result.map_error(storage.failure),
  )
  case found.rows {
    [row, ..] -> #(row.initial_id, row.latest)
    [] -> #("", "")
  }
}

fn optional(id: String) -> Option(String) {
  case id {
    "" -> None
    _ -> Some(id)
  }
}

pub fn initial(
  db: pog.Connection,
  session: String,
) -> Result(Option(String), storage.Failure) {
  use pair <- result.map(ids(db, session))
  optional(pair.0)
}

pub fn expected(
  db: pog.Connection,
  session: String,
) -> Result(String, storage.Failure) {
  use #(initial, latest) <- result.map(ids(db, session))
  case latest {
    "" -> initial
    _ -> latest
  }
}

pub fn current(
  db: pog.Connection,
  session: String,
) -> Result(Option(String), storage.Failure) {
  use pair <- result.map(ids(db, session))
  optional(pair.1)
}

/// Latest continuation for each session, or an empty slot for its opening.
pub fn current_attempts(
  db: pog.Connection,
  sessions: List(String),
) -> Result(List(String), storage.Failure) {
  use found <- result.map(
    sql.current_attempts(db, sessions) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { row.latest })
}

pub fn previous(
  db: pog.Connection,
  session: String,
) -> Result(List(String), storage.Failure) {
  use found <- result.map(
    sql.executor_history(db, session) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) { row.previous_id })
}

pub fn lock_group(
  tx: pog.Connection,
  lead: String,
  call: String,
) -> Result(#(Int, Bool), storage.Failure) {
  use found <- result.try(
    sql.lock_group(tx, lead, call) |> result.map_error(storage.failure),
  )
  case found.rows {
    [row] -> Ok(#(row.generation, row.live))
    _ -> Error(storage.Defect("missing background split"))
  }
}

pub fn advance(
  db: pog.Connection,
  handle: String,
  previous: String,
  next: String,
) -> Result(Bool, storage.Failure) {
  use changed <- result.map(
    storage.write(db, sql.advance_attempt(_, handle, previous, next))
    |> result.map_error(storage.failure),
  )
  changed.count == 1
}

pub fn close_seen(
  db: pog.Connection,
  lead: String,
  call: String,
  generation: Int,
) -> Result(Nil, storage.Failure) {
  storage.write(db, sql.close_seen(_, lead, call, generation))
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub fn command(
  tx: pog.Connection,
  lead: String,
  key: String,
) -> Result(Option(#(String, String)), storage.Failure) {
  use found <- result.map(
    sql.read_command(tx, lead, key) |> result.map_error(storage.failure),
  )
  list.first(found.rows)
  |> result.map(fn(row) { #(row.digest, row.response) })
  |> option.from_result
}

pub fn save(
  db: pog.Connection,
  lead: String,
  key: String,
  handle: String,
  attempt: String,
  action: String,
  digest: String,
  response: String,
) -> Result(Nil, storage.Failure) {
  storage.write(db, sql.save_command(
    _,
    lead,
    key,
    handle,
    attempt,
    action,
    digest,
    response,
  ))
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub fn notice_key(task: String, attempt: String, kind: String) -> String {
  case attempt {
    "" -> domain.notice_key(task, kind)
    _ -> domain.notice_key(task, attempt <> ":" <> kind)
  }
}

pub fn lock_background(
  tx: pog.Connection,
  lead: String,
) -> Result(List(#(String, String, Bool, String)), storage.Failure) {
  use found <- result.map(
    sql.lock_background(tx, lead) |> result.map_error(storage.failure),
  )
  list.map(found.rows, fn(row) {
    #(
      row.session_id,
      notice_key(row.task_id, row.attempt, "completion"),
      row.expired,
      row.attempt,
    )
  })
}
