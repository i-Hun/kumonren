//// Personal card dispatch, the opening fence and the creating conversation.

import audit
import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import task_threads.{type Run}
import tasks
import tasks/checks
import tasks/domain
import tasks/heartbeat/sql as heartbeat
import tasks/personal/sql
import tasks/ports
import tasks/postgres as shared

fn checked(value: Result(a, ports.StoreError)) -> Result(a, tasks.Refusal) {
  tasks.answered(value, fn(found) { found })
}

fn query(
  value: Result(pog.Returned(a), pog.QueryError),
) -> Result(List(a), tasks.Refusal) {
  checked(shared.query(value)) |> result.map(fn(found) { found.rows })
}

/// Serialize a chat-plan edit with assignment before checking its target.
pub fn lock_plan(
  tx: pog.Connection,
  board: String,
  task: String,
) -> Result(Nil, tasks.Refusal) {
  use _ <- result.try(checked(shared.rule(checks.check_task(board, task))))
  use _ <- result.try(checked(shared.lock_board(tx, board)))
  use #(row, _) <- result.try(checked(shared.lock(tx, board, task)))
  use <- bool.guard(row.assignee != None, Error(tasks.NotAllowed))
  Ok(Nil)
}

pub fn origin(
  tx: pog.Connection,
  board: String,
  task: String,
  session: String,
  turn: String,
) -> Result(Nil, tasks.Refusal) {
  use saved <- result.try(
    checked(shared.query(sql.save_origin(tx, board, task, session, turn))),
  )
  use <- bool.guard(saved.count != 1, Error(tasks.NotAllowed))
  Ok(Nil)
}

pub type PendingStop =
  sql.PendingStopsRow

pub fn pending_stops(
  db: pog.Connection,
) -> Result(List(PendingStop), tasks.Refusal) {
  query(sql.pending_stops(db))
}

pub fn stopped(
  db: pog.Connection,
  stop: PendingStop,
) -> Result(Nil, tasks.Refusal) {
  sql.stopped(db, stop.task_id, stop.claim_no, stop.session_id, stop.turn_id)
  |> shared.query
  |> checked
  |> result.replace(Nil)
}

pub type Notice =
  sql.PendingRow

pub fn pending(db: pog.Connection) -> Result(List(Notice), tasks.Refusal) {
  query(sql.pending(db))
}

pub fn deliver(
  tx: pog.Connection,
  id: Int,
  session: String,
  turn: String,
) -> Result(Bool, storage.Failure) {
  sql.deliver_notice(tx, id, session, turn)
  |> result.map(fn(saved) { saved.count == 1 })
  |> result.map_error(storage.failure)
}

pub type Candidate =
  sql.DispatchableRow

pub fn dispatchable(
  db: pog.Connection,
) -> Result(List(Candidate), tasks.Refusal) {
  query(sql.dispatchable(db))
}

pub fn opened(
  tx: pog.Connection,
  run: Run,
  seconds: Int,
) -> Result(Nil, tasks.Refusal) {
  use saved <- result.try(
    checked(
      shared.query(sql.mark_opened(
        tx,
        run.task,
        run.claim_no,
        run.starter,
        run.session_id,
        run.turn_id,
      )),
    ),
  )
  use <- bool.guard(saved.count != 1, Error(tasks.StaleClaim))
  renew(tx, run, seconds)
}

pub fn renew(
  db: pog.Connection,
  run: Run,
  seconds: Int,
) -> Result(Nil, tasks.Refusal) {
  use saved <- result.try(
    checked(
      shared.query(sql.renew(db, run.task, run.claim_no, run.turn_id, seconds)),
    ),
  )
  use <- bool.guard(saved.count != 1, Error(tasks.StaleClaim))
  Ok(Nil)
}

pub type Opening {
  Unsent
  Bound(session: String, turn: String)
  Erased
}

pub fn opening(
  db: pog.Connection,
  board: String,
  task: String,
  revision: Int,
) -> Result(Opening, tasks.Refusal) {
  use rows <- result.try(query(sql.opening(db, board, task, revision)))
  case rows {
    [sql.OpeningRow(False, _, _)] -> Ok(Unsent)
    [sql.OpeningRow(True, _, "")] -> Ok(Erased)
    [sql.OpeningRow(True, session, turn)] -> Ok(Bound(session, turn))
    _ -> Error(tasks.UnknownTask)
  }
}

pub type Failure {
  OpeningFailed
  TurnFailed(session: String, turn: String)
  ConversationDeleted
  ModelRetired
}

/// A failed opening must not release a turn accepted by a competing hub.
/// The failure and the release/block always commit together.
pub fn failed(
  db: pog.Connection,
  board: String,
  task: String,
  revision: Int,
  failure: Failure,
  reason: String,
  notice: Option(tasks.SystemNotice),
) -> Result(Nil, tasks.Refusal) {
  use tx <- storage.transaction(db, tasks.failure)
  use #(row, current) <- result.try(checked(shared.lock(tx, board, task)))
  use <- bool.guard(
    current.status != domain.Running
      || current.claim_no != revision
      || row.assignee != Some("agent"),
    Error(tasks.StaleClaim),
  )
  use state <- result.try(opening(tx, board, task, revision))
  let expected = case failure {
    OpeningFailed | ModelRetired -> Unsent
    ConversationDeleted -> Erased
    TurnFailed(session, turn) -> Bound(session, turn)
  }
  use <- bool.guard(state != expected, Error(tasks.StaleClaim))
  // After an outage the opening may have expired before it could bind.
  // Restore only this locked claim, within the transaction that ends it.
  use _ <- result.try(case current.lease {
    domain.AfterLease ->
      checked(shared.changed(heartbeat.extend_lease(tx, task, 60)))
    domain.WithinLease -> Ok(Nil)
  })
  let store = tasks.postgres_recorded(tx, audit.Engine)
  use <- bool.lazy_guard(
    failure == ConversationDeleted || failure == ModelRetired,
    fn() {
      tasks.block_noticed(
        store,
        board,
        task,
        revision,
        tasks.NeedsInput,
        reason,
        notice,
      )
      |> result.replace(Nil)
    },
  )
  let code = notice |> option.map(tasks.notice_code) |> option.unwrap("")
  use counts <- result.try(query(sql.failed(tx, task, revision, reason, code)))
  case counts {
    [sql.FailedRow(n)] if n < 2 -> tasks.release(store, board, task, revision)
    [sql.FailedRow(_)] ->
      tasks.block_noticed(
        store,
        board,
        task,
        revision,
        tasks.Transient,
        reason,
        notice,
      )
    _ -> Error(tasks.StaleClaim)
  }
  |> result.replace(Nil)
}
