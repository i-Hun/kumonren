//// Board defaults and per-card choices. The hub checks who may change a
//// model and which names the operator permits. Stored names remain visible
//// when they are no longer available; they must not silently fall back.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import tasks
import tasks/checks
import tasks/claim_rows
import tasks/domain
import tasks/failure
import tasks/models/sql
import tasks/postgres as shared

pub fn setting(
  db: pog.Connection,
  board: String,
) -> Result(Option(String), tasks.Refusal) {
  use _ <- result.try(valid(checks.check_identifier(board, "board_id")))
  use found <- result.map(checked(shared.query(sql.read_setting(db, board))))
  case found.rows {
    [] -> None
    [row, ..] -> row.model
  }
}

pub fn purposes(
  db: pog.Connection,
  board: String,
) -> Result(List(#(String, String)), tasks.Refusal) {
  use found <- result.map(checked(shared.query(sql.read_purposes(db, board))))
  list.map(found.rows, fn(row) { #(row.purpose, row.model) })
}

/// Hold an explicit model choice against replacement or deletion.
pub fn try_hold_purpose(
  transaction: pog.Connection,
  board: String,
  purpose: String,
) -> Result(Option(String), tasks.Refusal) {
  use found <- result.map(
    checked(shared.query(sql.hold_purpose(transaction, board, purpose))),
  )
  case found.rows {
    [row] -> Some(row.model)
    _ -> None
  }
}

pub fn configure_purpose(
  db: pog.Connection,
  board: String,
  purpose: String,
  model: Option(String),
  key: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  use _ <- result.try(valid(checks.model(model)))
  let digest = shared.digest([purpose, option.unwrap(model, "")])
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use <- once(tx, board, "purpose", key, digest)
  case model {
    None ->
      checked(shared.query(sql.clear_purpose(tx, board, purpose)))
      |> result.replace(Nil)
    Some(name) ->
      checked(shared.changed(sql.set_purpose(tx, board, purpose, name)))
  }
}

/// The ordered backup models of each purpose that has any.
pub fn backups(
  db: pog.Connection,
  board: String,
) -> Result(List(#(String, List(String))), tasks.Refusal) {
  use found <- result.map(checked(shared.query(sql.read_backups(db, board))))
  found.rows
  |> list.chunk(fn(row) { row.purpose })
  |> list.filter_map(fn(rows) {
    use first <- result.map(list.first(rows))
    #(first.purpose, list.map(rows, fn(row) { row.model }))
  })
}

/// Replaces the whole chain of a purpose; an empty list removes it.
pub fn configure_backups(
  db: pog.Connection,
  board: String,
  purpose: String,
  models: List(String),
  key: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  use _ <- result.try(
    list.try_each(models, fn(name) { valid(checks.model(Some(name))) }),
  )
  use <- bool.guard(
    list.unique(models) != models,
    Error(tasks.Invalid("backups")),
  )
  let digest = shared.digest([purpose, ..models])
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use <- once(tx, board, "backups", key, digest)
  use _ <- result.try(
    checked(shared.query(sql.clear_backups(tx, board, purpose))),
  )
  list.index_map(models, fn(name, index) { #(index + 1, name) })
  |> list.try_each(fn(entry) {
    checked(
      shared.changed(sql.add_backup(tx, board, purpose, entry.0, entry.1)),
    )
  })
}

/// Concurrent workers must both use the winning choice. A second statement
/// sees the conflicting row even if the insert waited for its commit.
pub fn pin(
  db: pog.Connection,
  board: String,
  purpose: String,
  operation: String,
  model: String,
  source: String,
) -> Result(#(String, String), tasks.Refusal) {
  use found <- result.try(
    checked(
      shared.query(sql.pin_model(db, board, purpose, operation, model, source)),
    ),
  )
  case found.rows {
    [row] -> Ok(#(row.model, row.source))
    _ -> {
      use previous <- result.try(pinned(db, board, purpose, operation))
      option.to_result(previous, tasks.TryAgain)
    }
  }
}

pub fn pinned(
  db: pog.Connection,
  board: String,
  purpose: String,
  operation: String,
) -> Result(Option(#(String, String)), tasks.Refusal) {
  use found <- result.map(
    checked(shared.query(sql.read_pin(db, board, purpose, operation))),
  )
  case found.rows {
    [row] -> Some(#(row.model, row.source))
    _ -> None
  }
}

/// `None` clears the setting, exposing the original chat of each unstarted
/// card with no choice of its own. An attempt in progress is unaffected.
pub fn configure(
  db: pog.Connection,
  board: String,
  model: Option(String),
  key: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  use _ <- result.try(valid(checks.model(model)))
  let name = option.unwrap(model, "")
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use <- once(tx, board, "setting", key, shared.digest([name]))
  use previous <- result.try(setting(tx, board))
  use <- bool.guard(previous == model, Ok(Nil))
  use _ <- result.try(checked(shared.query(sql.lock_inheriting(tx, board))))
  checked(shared.changed(sql.configure(tx, board, name)))
}

/// A member may choose again between attempts. The revision is the last
/// claim seen, so a late edit cannot silently change a new attempt.
/// Only a chat plan may be reclaimed here after its lease lapses.
pub fn choose(
  db: pog.Connection,
  board: String,
  task: String,
  revision: Int,
  model: Option(String),
  key: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  use _ <- result.try(valid(checks.check_identifier(task, "task_id")))
  use _ <- result.try(valid(checks.model(model)))
  let name = option.unwrap(model, "")
  let digest = shared.digest([int.to_string(revision), name])
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use <- once(tx, board, "card/" <> task, key, digest)
  use #(row, current) <- result.try(checked(shared.lock(tx, board, task)))
  use <- bool.guard(current.claim_no != revision, Error(tasks.StaleClaim))
  use _ <- result.try(case current.status, board {
    domain.Ready, _ | domain.Todo, _ -> Ok(Nil)
    domain.Running, "person/" <> _ if row.assignee == None ->
      expire(tx, task, current)
    domain.Running, _
    | domain.Blocked, _
    | domain.Review, _
    | domain.Done, _
    | domain.Cancelled, _
    -> Error(tasks.NotAllowed)
  })
  use <- bool.guard(row.card_model == model, Ok(Nil))
  checked(shared.changed(sql.choose(tx, task, name)))
}

fn expire(
  tx: pog.Connection,
  task: String,
  current: domain.Current,
) -> Result(Nil, tasks.Refusal) {
  use status <- result.try(checked(claim_rows.expire(tx, task, current)))
  use <- bool.guard(status != domain.Ready, Error(tasks.NotAllowed))
  checked(shared.set_status(tx, task, status))
}

/// The hub has verified the old part receipt and holds its turn and board
/// until the link commits. Never reclaim an unmodelled attempt to release it.
pub fn release_legacy(
  db: pog.Connection,
  board: String,
  task: String,
  revision: Int,
  session: String,
  turn: String,
) -> Result(Nil, tasks.Refusal) {
  use _ <- result.try(case board {
    "person/" <> _ -> Ok(Nil)
    _ -> Error(tasks.NotAllowed)
  })
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use #(_, current) <- result.try(checked(shared.lock(tx, board, task)))
  use <- bool.guard(
    current.status != domain.Running || current.claim_no != revision,
    Error(tasks.StaleClaim),
  )
  use found <- result.try(
    checked(shared.query(sql.legacy_claim(tx, task, revision, session, turn))),
  )
  use <- bool.guard(found.count != 1, Error(tasks.NotAllowed))
  use <- bool.lazy_guard(current.lease == domain.AfterLease, fn() {
    expire(tx, task, current)
  })
  let released = tasks.release(tasks.postgres(tx), board, task, revision)
  // The clock can cross the deadline even while we hold the card lock.
  use <- bool.lazy_guard(released == Error(tasks.StaleClaim), fn() {
    use #(_, now) <- result.try(checked(shared.read(tx, board, task)))
    expire(tx, task, now)
  })
  result.replace(released, Nil)
}

/// The caller creates the cards in this same transaction. A replay with a
/// shorter list must not be mistaken for a retry of just the first cards.
pub fn plan(
  tx: pog.Connection,
  board: String,
  key: String,
  digest: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  once(tx, board, "plan", key, digest, fn() { Ok(Nil) })
}

/// Not a card turn, a legacy attempt without a model, or its pinned name.
/// The task lease may lapse while the turn is still running. Conflicting
/// bindings must never let a turn switch to an arbitrary model.
pub fn for_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(Option(Option(String)), tasks.Refusal) {
  use bound <- result.map(binding(db, turn_id))
  option.map(bound, fn(info) { info.0 })
}

/// Whether the turn works on a card, or reviews one, without a person.
pub fn is_agent_work(
  database: pog.Connection,
  turn_id: String,
) -> Result(Bool, tasks.Refusal) {
  use found <- result.map(
    checked(shared.query(sql.agent_work(database, turn_id))),
  )
  list.any(found.rows, fn(row) { row.works })
}

pub fn binding(
  db: pog.Connection,
  turn_id: String,
) -> Result(Option(#(Option(String), String, String)), tasks.Refusal) {
  use found <- result.try(checked(shared.query(sql.for_turn(db, turn_id))))
  case found.rows {
    [] -> Ok(None)
    [row, ..rest] -> {
      use <- bool.guard(
        list.any(rest, fn(other) { other.model != row.model }),
        Error(tasks.NotAllowed),
      )
      let model = case row.model {
        "" -> None
        name -> Some(name)
      }
      let source = case rest {
        [] -> row.source
        _ -> "card"
      }
      Ok(Some(#(model, row.purpose, source)))
    }
  }
}

fn once(
  tx: pog.Connection,
  board: String,
  operation: String,
  key: String,
  digest: String,
  apply: fn() -> Result(Nil, tasks.Refusal),
) -> Result(tasks.Outcome, tasks.Refusal) {
  use _ <- result.try(valid(checks.check_identifier(board, "board_id")))
  use _ <- result.try(valid(checks.check_identifier(key, "request_key")))
  use _ <- result.try(checked(shared.lock_board(tx, board)))
  use previous <- result.try(
    checked(shared.query(sql.read_request(tx, board, operation, key))),
  )
  case previous.rows {
    [row] if row.digest == digest -> Ok(tasks.Repeated)
    [] -> {
      use _ <- result.try(apply())
      use _ <- result.map(
        checked(
          shared.changed(sql.save_request(tx, board, operation, key, digest)),
        ),
      )
      tasks.Applied
    }
    _ -> Error(tasks.IdReused)
  }
}

fn valid(rule: Result(Nil, domain.Refusal)) -> Result(Nil, tasks.Refusal) {
  checked(shared.rule(rule))
}

fn checked(outcome: Result(a, failure.Error)) -> Result(a, tasks.Refusal) {
  tasks.answered(outcome, fn(value) { value })
}
