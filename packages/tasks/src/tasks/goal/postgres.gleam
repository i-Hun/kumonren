//// PostgreSQL helpers for changes to a plan and its deferred start.

import gleam/bool
import gleam/result
import pog
import storage
import tasks
import tasks/goal/sql
import tasks/postgres as shared

/// A member may have edited the card after the caller checked its evidence
/// requirements or before a schedule could be written.
pub fn if_current(
  db: pog.Connection,
  task: tasks.Task,
  apply: fn(pog.Connection) -> Result(Nil, tasks.Refusal),
) -> Result(Nil, tasks.Refusal) {
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use rows <- result.try(
    query(sql.lock_plan_card(tx, task.task_id), fn(rows) { rows }),
  )
  use board <- result.try(case rows {
    [row] -> Ok(row.board_id)
    _ -> Error(tasks.NotAllowed)
  })
  // Read again after the lock: a board setting may have changed while we
  // waited without changing the card row itself.
  use latest <- result.try(tasks.get(tasks.postgres(tx), board, task.task_id))
  use <- bool.guard(
    latest.title != task.title
      || latest.body != task.body
      || latest.claim_no != task.claim_no
      || latest.assignment_no != task.assignment_no
      || latest.model != task.model
      || latest.model_source != task.model_source,
    Error(tasks.NotAllowed),
  )
  apply(tx)
}

/// A statement that writes only a card that has not started.
pub fn changed(
  database: pog.Connection,
  write: fn(pog.Connection) -> Result(pog.Returned(row), pog.QueryError),
) -> Result(Nil, tasks.Refusal) {
  use rows <- result.try(
    query(storage.write(database, write), fn(rows) { rows }),
  )
  case rows {
    [] -> Error(tasks.NotAllowed)
    [_, ..] -> Ok(Nil)
  }
}

pub fn done(
  database: pog.Connection,
  write: fn(pog.Connection) -> Result(pog.Returned(row), pog.QueryError),
) -> Result(Nil, tasks.Refusal) {
  query(storage.write(database, write), fn(_) { Nil })
}

pub fn query(
  returned: Result(pog.Returned(row), pog.QueryError),
  to: fn(List(row)) -> a,
) -> Result(a, tasks.Refusal) {
  shared.query(returned)
  |> tasks.answered(fn(returned: pog.Returned(row)) { to(returned.rows) })
}
