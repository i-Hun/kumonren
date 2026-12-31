//// Public file of the tasks module for the cards whose result a limit leaves to
//// a person, whatever held when they were made.

import gleam/result
import pog
import tasks
import tasks/person_accepts/sql
import tasks/postgres as shared

/// A person accepts the result of this card of the agent once it is there.
pub fn require_person(
  database: pog.Connection,
  board: String,
  task: String,
) -> Result(Nil, tasks.Refusal) {
  shared.query(sql.require_person(database, board, task))
  |> tasks.answered(fn(_) { Nil })
}

/// The submission that the reviewing agents approved waits for a person.
pub fn leave_to_person(
  database: pog.Connection,
  board: String,
  task: tasks.Task,
) -> Result(Nil, tasks.Refusal) {
  use count <- result.try(
    shared.query(sql.leave_to_person(
      database,
      board,
      task.task_id,
      task.claim_no,
    ))
    |> tasks.answered(fn(found) { found.count }),
  )
  case count {
    1 -> Ok(Nil)
    _ -> Error(tasks.StaleClaim)
  }
}
