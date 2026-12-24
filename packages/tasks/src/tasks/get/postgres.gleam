//// PostgreSQL adapter of the get slice. One statement reads the whole task.

import gleam/result
import pog
import tasks/domain
import tasks/ports
import tasks/postgres as shared

/// Without a lock: the task may change before the caller acts.
pub fn get(
  db: pog.Connection,
  board_id: String,
  task_id: String,
) -> Result(domain.Task, ports.StoreError) {
  use #(row, current) <- result.try(shared.read(db, board_id, task_id))
  use block <- result.map(shared.block(row.block_reason, row.block_note))
  domain.Task(
    task_id:,
    title: row.title,
    body: row.body,
    review_required: row.review_required,
    status: current.status,
    claim_no: row.claim_no,
    block:,
    parents: row.parents,
    assignee: row.assignee,
    assignment_no: row.assignment_no,
  )
}
