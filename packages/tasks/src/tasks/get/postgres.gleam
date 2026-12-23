//// PostgreSQL adapter of the get slice. One statement reads the whole task.

import gleam/option.{None, Some}
import gleam/result
import pog
import tasks/codec
import tasks/domain
import tasks/ports
import tasks/postgres as shared

pub fn get(
  db: pog.Connection,
  board_id: String,
  task_id: String,
) -> Result(domain.Task, ports.StoreError) {
  use #(row, current) <- result.try(shared.read(db, board_id, task_id))
  use block <- result.map(case row.block_reason, row.block_note {
    Some(reason), Some(note) ->
      codec.reason_from_text(reason)
      |> result.map(fn(reason) { Some(#(reason, note)) })
      |> result.replace_error(ports.StoreDefect(detail: "unknown reason"))
    _, _ -> Ok(None)
  })
  domain.Task(
    task_id:,
    title: row.title,
    body: row.body,
    review_required: row.review_required,
    status: current.status,
    claim_no: row.claim_no,
    block:,
    parents: row.parents,
  )
}
