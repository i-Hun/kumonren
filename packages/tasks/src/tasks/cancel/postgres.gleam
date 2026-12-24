//// PostgreSQL adapter of the cancel slice. A cancelled task is not done, so no
//// other task changes and the board is not held.

import gleam/result
import pog
import tasks/domain
import tasks/ports
import tasks/postgres as shared

pub fn cancel(
  db: pog.Connection,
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
      use _ <- result.map(case current.status {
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
      domain.Apply
    }
  }
}
