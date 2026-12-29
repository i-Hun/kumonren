//// A separate read-only projection. A source owns its cursor and its items;
//// neither is a wiki.page, a version, or evidence for a writer.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import pog
import storage
import wiki/sources/sql

pub type Source {
  Source(
    scope: String,
    server: String,
    kind: String,
    owner: String,
    place: String,
    minutes: Int,
  )
}

pub type Status {
  Status(
    server: String,
    kind: String,
    minutes: Int,
    last_success: String,
    error: String,
  )
}

pub type Job {
  Job(
    id: Int,
    scope: String,
    server: String,
    kind: String,
    owner: String,
    place: String,
    cursor: String,
    lease: Int,
  )
}

pub type Batch {
  Batch(cursor: String, changes: List(Change))
}

pub type Change {
  Put(item: String, version: String, title: String, body: String, url: String)
  Remove(item: String)
}

pub type Page {
  Page(
    id: Int,
    scope: String,
    server: String,
    kind: String,
    place: String,
    item: String,
    version: String,
    title: String,
    body: String,
    url: String,
  )
}

pub fn valid_schedule(kind: String, minutes: Int) -> Bool {
  { kind == "tracker" || kind == "document" || kind == "repository" }
  && { minutes == 0 || { minutes >= 5 && minutes <= 1440 } }
}

/// The server name and destination come from the catalog, not a URL in the
/// request. Zero minutes removes the source even if the server is gone.
pub fn configure(
  database: pog.Connection,
  source: Source,
  authorize: fn(pog.Connection) -> Result(Bool, storage.Failure),
) -> Result(Bool, storage.Failure) {
  let Source(scope:, server:, kind:, owner:, place:, minutes:) = source
  use <- bool.guard(
    !valid_schedule(kind, minutes) || !string.starts_with(scope, "team/"),
    Ok(False),
  )
  use tx <- storage.transaction(database, on_failure: fn(error) { error })
  use allowed <- result.try(authorize(tx))
  use <- bool.guard(!allowed, Ok(False))
  use switches <- result.try(run(sql.lock_scope(tx, scope)))
  use <- bool.guard(switches.count != 2, Ok(False))
  case minutes {
    0 -> run(sql.disconnect(tx, scope, server, kind)) |> result.replace(True)
    _ -> {
      use saved <- result.map(
        run(sql.configure(tx, scope, server, kind, owner, place, minutes)),
      )
      saved.count == 1
    }
  }
}

pub fn claim(database: pog.Connection) -> Result(Option(Job), storage.Failure) {
  use found <- result.map(run(storage.write(database, sql.claim)))
  case found.rows {
    [] -> None
    [row, ..] ->
      Some(Job(
        row.id,
        row.scope,
        row.server,
        row.kind,
        row.owner_id,
        row.place,
        row.position_token,
        row.lease,
      ))
  }
}

/// Reject a malformed batch as a whole, never skip a change. The cursor is
/// opaque, so even an unchanged cursor must not serve as a fencing token.
pub fn valid_batch(previous: String, batch: Batch) -> Bool {
  let Batch(cursor:, changes:) = batch
  bounded(cursor, 2048)
  && { changes == [] || cursor != previous }
  && list.length(changes) <= 50
  && list.all(changes, valid_change)
  && list.length(list.unique(list.map(changes, fn(change) { change.item })))
  == list.length(changes)
}

fn bounded(value: String, limit: Int) -> Bool {
  value != ""
  && string.code_unit_size(value) <= limit
  && !string.contains(value, "\u{0000}")
}

fn valid_change(change: Change) -> Bool {
  use <- bool.guard(!bounded(change.item, 256), False)
  case change {
    Remove(_) -> True
    Put(_, version, title, body, url) ->
      bounded(version, 256)
      && bounded(title, 512)
      && string.trim(title) != ""
      && { body == "" || bounded(body, 50_000) }
      && bounded(url, 2048)
      && original(url)
  }
}

fn original(url: String) -> Bool {
  use <- bool.guard(
    !string.starts_with(url, "https://")
      || list.any(["\\", " ", "\n", "\t", "\r"], string.contains(url, _)),
    False,
  )
  case uri.parse(url) {
    Ok(uri.Uri(port: Some(port), ..)) if port < 1 || port > 65_535 -> False
    Ok(uri.Uri(scheme: Some("https"), host: Some(host), userinfo: None, ..))
      if host != ""
    -> !string.starts_with(host, ".") && !string.contains(host, "..")
    _ -> False
  }
}

/// Consume the lease and commit all changes in the same transaction. An
/// overtaken worker cannot record even a failure against a newer position.
pub fn finish(
  database: pog.Connection,
  job: Job,
  answer: Result(Batch, error),
  authorize: fn(pog.Connection) -> Result(Bool, storage.Failure),
) -> Result(Bool, storage.Failure) {
  let accepted = case answer {
    Ok(batch) -> valid_batch(job.cursor, batch)
    Error(_) -> False
  }
  use tx <- storage.transaction(database, on_failure: fn(error) { error })
  use allowed <- result.try(authorize(tx))
  use switches <- result.try(run(sql.lock_scope(tx, job.scope)))
  use <- bool.guard(switches.count != 2, Ok(False))
  case answer {
    Ok(batch) if allowed && accepted -> {
      use saved <- result.try(
        run(sql.finish(tx, job.id, job.lease, False, batch.cursor)),
      )
      use <- bool.guard(saved.count != 1, Ok(False))
      list.try_each(batch.changes, apply_change(tx, job.id, _))
      |> result.replace(True)
    }
    _ ->
      run(sql.finish(tx, job.id, job.lease, True, "")) |> result.replace(False)
  }
}

fn apply_change(
  tx: pog.Connection,
  id: Int,
  change: Change,
) -> Result(Nil, storage.Failure) {
  case change {
    Put(item, version, title, body, url) ->
      sql.put(tx, id, item, version, title, body, url)
    Remove(item) -> sql.remove(tx, id, item)
  }
  |> run
  |> result.replace(Nil)
}

pub fn status(
  database: pog.Connection,
  scope: String,
) -> Result(List(Status), storage.Failure) {
  use found <- result.map(run(sql.status(database, scope)))
  list.map(found.rows, fn(row) {
    let error = case row.failed {
      True -> "sync_failed"
      False -> ""
    }
    Status(row.server, row.kind, row.minutes, row.last_success, error)
  })
}

/// Candidates only. A caller must obtain a live grant for every item and
/// revision before returning any fields. One extra row indicates more work.
pub fn pages(
  database: pog.Connection,
  scope: String,
  after: Int,
) -> Result(List(Page), storage.Failure) {
  use found <- result.map(run(sql.pages(database, scope, after)))
  list.map(found.rows, fn(row) {
    Page(
      row.id,
      scope,
      row.server,
      row.kind,
      row.place,
      row.item,
      row.revision,
      row.title,
      row.body,
      row.url,
    )
  })
}

fn run(done: Result(a, pog.QueryError)) -> Result(a, storage.Failure) {
  result.map_error(done, storage.failure)
}
