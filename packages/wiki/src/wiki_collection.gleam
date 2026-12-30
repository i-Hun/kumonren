//// A pass leases one item. The lease is a fencing token, not the billing key:
//// another hub recovering the same item must ask for the same paid answer.

import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import pog
import storage
import wiki/collection/sql
import wiki_erasure

pub type Status {
  Status(
    paused: Bool,
    last_at: String,
    changes: Int,
    tokens: Int,
    pages: List(#(String, String)),
  )
}

pub type Job {
  Job(
    id: Int,
    key: String,
    lease: Int,
    person: String,
    source: String,
    text: String,
    record_id: String,
    revision: String,
    session_id: String,
    source_at: Option(Timestamp),
  )
}

pub type Cursor {
  Cursor(person: String, revision: String, record_id: String)
}

fn scope(person: String) -> String {
  "personal/" <> person
}

fn person(scope: String) -> String {
  string.drop_start(scope, 9)
}

fn key(id: Int) -> String {
  "wiki-collection-" <> int.to_string(id)
}

pub fn status(
  database: pog.Connection,
  person: String,
) -> Result(Status, storage.Failure) {
  use found <- result.map(run(sql.status(database, scope(person))))
  case found.rows {
    [row, ..] -> {
      let pages =
        list.filter_map(found.rows, fn(one) {
          case one.page_id {
            "" -> Error(Nil)
            id -> Ok(#(id, one.title))
          }
        })
      Status(row.paused, row.last_at, row.changes, row.tokens, pages)
    }
    [] -> Status(False, "", 0, 0, [])
  }
}

pub fn pause(
  database: pog.Connection,
  person: String,
  paused: Bool,
) -> Result(Nil, storage.Failure) {
  run(storage.write(database, sql.pause(_, scope(person), paused)))
  |> result.replace(Nil)
}

/// Only the authenticated person's original words, before attachment lines.
pub fn message(
  transaction: pog.Connection,
  person: String,
  session_id: String,
  name: String,
  sequence: Int,
  text: String,
) -> Result(Nil, storage.Failure) {
  run(sql.message(transaction, scope(person), session_id, sequence, name, text))
  |> result.replace(Nil)
}

/// Serialize a personal memory mutation with the keyset reader: an insert
/// committing out of timestamp order must not fall behind the cursor.
pub fn lock_memory(
  transaction: pog.Connection,
  person: String,
) -> Result(Nil, storage.Failure) {
  run(sql.lock_scan(transaction, scope(person))) |> result.replace(Nil)
}

pub fn scan(
  transaction: pog.Connection,
) -> Result(Option(Cursor), storage.Failure) {
  use found <- result.map(run(sql.scan(transaction)))
  case found.rows {
    [row, ..] -> Some(Cursor(person(row.scope), row.memory_time, row.memory_id))
    [] -> None
  }
}

pub fn advance(
  transaction: pog.Connection,
  cursor: Cursor,
  screened: Option(String),
) -> Result(Nil, storage.Failure) {
  let Cursor(person:, revision:, record_id:) = cursor
  use _ <- result.try(
    run(sql.advance(transaction, scope(person), revision, record_id)),
  )
  case screened {
    None -> Ok(Nil)
    Some(text) ->
      run(sql.memory(transaction, scope(person), record_id, revision, text))
      |> result.replace(Nil)
  }
}

pub fn claim(database: pog.Connection) -> Result(Option(Job), storage.Failure) {
  use found <- result.map(run(storage.write(database, sql.claim)))
  case found.rows {
    [] -> None
    [row, ..] ->
      Some(
        Job(
          row.id,
          key(row.id),
          row.lease,
          person(row.scope),
          row.source,
          row.body,
          row.record_id,
          row.memory_revision,
          row.session_id,
          case row.has_source_at {
            True -> Some(row.source_at)
            False -> None
          },
        ),
      )
  }
}

pub fn present(
  transaction: pog.Connection,
  job: Job,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(run(sql.lock_evidence(transaction, job.id)))
  found.count == 1
}

pub fn active(
  database: pog.Connection,
  job: Job,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(run(sql.active(database, job.id, job.lease)))
  found.count == 1
}

/// Return an unsent job without consuming it if the person already resumed.
pub fn release(
  database: pog.Connection,
  job: Job,
) -> Result(Nil, storage.Failure) {
  run(storage.write(database, sql.release(_, job.id, job.lease)))
  |> result.replace(Nil)
}

/// Delay the next claim without changing the row or its payment key.
pub fn postpone(
  database: pog.Connection,
  job: Job,
  minutes: Int,
) -> Result(Nil, storage.Failure) {
  run(storage.write(database, sql.postpone(_, job.id, job.lease, minutes)))
  |> result.replace(Nil)
}

/// Switches and evidence stay locked through all page writes. An eraser
/// either sees every resulting page or has already removed the job.
pub fn finish(
  database: pog.Connection,
  job: Job,
  tokens: Int,
  save: fn(pog.Connection) -> Result(Int, storage.Failure),
) -> Result(Int, storage.Failure) {
  use transaction <- storage.transaction(database, on_failure: fn(failure) {
    failure
  })
  use live <- result.try(active(transaction, job))
  case live {
    False -> release(transaction, job) |> result.replace(0)
    True -> {
      use changes <- result.try(save(transaction))
      run(sql.finish(transaction, job.id, job.lease, changes, tokens))
      |> result.replace(changes)
    }
  }
}

/// Return the paid request ids to the caller for the same erasure transaction.
pub fn conversations(
  transaction: pog.Connection,
  ids: List(String),
) -> Result(List(String), storage.Failure) {
  use gone <- result.try(run(sql.forget_sessions(transaction, ids)))
  forget(
    transaction,
    list.map(gone.rows, fn(row) { #(row.scope, row.source, row.id) }),
  )
}

pub fn memories(
  transaction: pog.Connection,
  ids: List(String),
) -> Result(List(String), storage.Failure) {
  use gone <- result.try(run(sql.forget_memories(transaction, ids)))
  forget(
    transaction,
    list.map(gone.rows, fn(row) { #(row.scope, row.source, row.id) }),
  )
}

fn forget(
  transaction: pog.Connection,
  gone: List(#(String, String, Int)),
) -> Result(List(String), storage.Failure) {
  let groups = list.group(gone, fn(row) { row.0 }) |> dict.to_list
  use Nil <- result.try(
    list.try_each(groups, fn(group) {
      wiki_erasure.personal_sources(
        transaction,
        group.0,
        list.map(group.1, fn(row) { row.1 }),
      )
    }),
  )
  Ok(list.map(gone, fn(row) { key(row.2) }))
}

fn run(done: Result(a, pog.QueryError)) -> Result(a, storage.Failure) {
  result.map_error(done, storage.failure)
}
