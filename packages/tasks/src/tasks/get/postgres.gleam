//// PostgreSQL adapter of the get slice. One statement reads the whole task.

import gleam/result
import pog
import tasks/domain
import tasks/ports
import tasks/postgres as shared
import tasks/priority

/// Without a lock: the task may change before the caller acts.
pub fn get(
  database: pog.Connection,
  board_id: String,
  task_id: String,
) -> Result(domain.Task, ports.StoreError) {
  use #(row, current) <- result.try(shared.read(database, board_id, task_id))
  use priority <- result.try(
    priority.from_rank(row.priority)
    |> result.replace_error(ports.StoreDefect(detail: "unknown priority")),
  )
  use block <- result.map(shared.block(
    row.block_reason,
    row.block_note,
    row.block_code,
  ))
  let #(model, model_source) = shared.model(row, current.status)
  domain.Task(
    task_id:,
    title: row.title,
    body: row.body,
    acceptance: current.acceptance,
    status: current.status,
    claim_no: row.claim_no,
    lease_expired: row.lease_expired,
    block:,
    parents: row.parents,
    assignee: row.assignee,
    assignment_no: row.assignment_no,
    comment_count: row.comment_count,
    model:,
    model_source:,
    agent_review: row.agent_review,
    priority:,
  )
}
