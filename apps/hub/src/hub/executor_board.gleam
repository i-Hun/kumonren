//// The lead has already locked the split and sessions and opened the next
//// turn. Transfer the board claim and its unread input in that transaction.

import delegation
import gleam/bool
import gleam/list
import gleam/result
import hub/split_scope
import hub/task_delivery
import hub/team_board/shared
import pog
import task_assignments
import task_threads
import tasks

pub fn resume(
  tx: pog.Connection,
  split: delegation.Split,
  part: delegation.Part,
  previous: String,
  next: String,
) -> Result(Nil, tasks.Refusal) {
  // A split always opens the first claim. Later claims keep its conversation
  // and the same quarantine fence, even after a release or a lease expiry.
  let origin =
    task_threads.Run(
      split_scope.board_id(split),
      part.task_id,
      1,
      part.session_id,
      previous,
      split.person,
    )
  use stopped <- result.try(
    task_assignments.attempt_stopped(tx, part.task_id, 1, split.person)
    |> result.map_error(task_delivery.failed),
  )
  use <- bool.guard(stopped, Error(tasks.NotAllowed))
  // The session lock keeps the set of consumed versions stable. A concurrent
  // edit has a fresh version and therefore no matching delivery receipt.
  use read <- result.try(task_delivery.read(tx, part.task_id))
  use moved <- result.try(task_threads.resume(
    tx,
    origin,
    next,
    shared.lease_seconds,
    list.map(read, fn(comment) { comment.0 }),
  ))
  task_delivery.deliver(tx, moved)
}
