//// The lead has already locked the split and sessions and opened the next
//// turn. Transfer the board claim and its unread input in that transaction.

import audit
import delegation
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context, Context}
import hub/split_scope
import hub/split_start
import hub/task_delivery
import hub/team_board/settle
import hub/team_board/shared
import hub/webhook/report
import pog
import task_assignments
import task_threads
import tasks

/// A Done turn need not wait for the next board poll. Settle precisely that
/// bound run, in the same transaction that may continue it.
pub fn complete(
  tx: pog.Connection,
  context: Context,
  split: delegation.Split,
  part: delegation.Part,
  turn: String,
  answer: String,
) -> Result(Nil, shared.Problem) {
  let board = split_start.board(context, split.person, split.team)
  let store = case context.webhooks {
    Some(_) -> tasks.postgres_telling(tx, audit.Engine, tell: report.card)
    None -> tasks.postgres_recorded(tx, audit.Engine)
  }
  // What the end of a card reads and writes beside the store, such as the
  // limits of the team, belongs to the same transaction.
  let context = Context(..context, database: tx)
  let board = shared.Board(..board, context:, store:)
  use card <- result.try(shared.get(board, part.task_id))
  use <- bool.guard(card.status == tasks.Done, Ok(Nil))
  let stale = shared.Refused(tasks.StaleClaim)
  use <- bool.guard(card.status != tasks.Running, Error(stale))
  use attempts <- result.try(shared.attempts(board, part.task_id))
  use attempt <- result.try(
    list.find(attempts, fn(attempt) { attempt.claim_no == card.claim_no })
    |> result.replace_error(stale),
  )
  settle.finish(board, card, attempt, run(split, part, turn), answer)
}

fn run(
  split: delegation.Split,
  part: delegation.Part,
  turn: String,
) -> task_threads.Run {
  task_threads.Run(
    split_scope.board_id(split),
    part.task_id,
    1,
    part.session_id,
    turn,
    split.person,
  )
}

pub fn resume(
  tx: pog.Connection,
  split: delegation.Split,
  part: delegation.Part,
  previous: String,
  next: String,
  kind: task_threads.ResumeKind,
) -> Result(Nil, tasks.Refusal) {
  let origin = run(split, part, previous)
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
    kind,
  ))
  task_delivery.deliver(tx, moved)
}
