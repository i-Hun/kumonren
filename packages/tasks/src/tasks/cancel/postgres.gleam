//// PostgreSQL adapter of the cancel slice. A cancelled task is not done, so no
//// other task changes and the board is not held.

import gleam/option.{None, Some}
import gleam/result
import pog
import tasks/domain
import tasks/ports
import tasks/postgres as shared

/// A running attempt is closed with the task, so its worker is refused from
/// this commit on.
pub fn cancel(
  db: pog.Connection,
  journal: shared.Journal,
  board_id: String,
  task_id: String,
) -> Result(domain.Step, ports.StoreError) {
  use tx <- shared.transaction(db)
  use #(_, current) <- result.try(shared.lock(tx, board_id, task_id))
  use move <- result.try(shared.rule(domain.cancel(current)))
  case move {
    domain.Unchanged -> Ok(domain.AlreadyDone)
    domain.MoveTo(status) -> {
      use _ <- result.try(shared.set_status(tx, task_id, status))
      use _ <- result.try(case current.status {
        domain.Running ->
          shared.close_claim(
            tx,
            task_id,
            current.claim_no,
            "cancelled",
            reason: "",
            note: "",
          )
        domain.Todo
        | domain.Ready
        | domain.Blocked
        | domain.Review
        | domain.Done
        | domain.Cancelled -> Ok(Nil)
      })
      use _ <- result.map(
        shared.record(
          tx,
          journal,
          "task.cancel",
          board_id,
          task_id,
          case current.claim_no {
            0 -> None
            number -> Some(number)
          },
        ),
      )
      domain.Apply
    }
  }
}
