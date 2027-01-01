//// Public task assignments, attempts and review.

import audit
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import tasks
import tasks/answer/handler as answer_handler
import tasks/assign/handler as assign_handler
import tasks/assign/sql as choices
import tasks/attempted
import tasks/attempts/handler as attempts_handler
import tasks/attempts/sql
import tasks/changes/sql as changes
import tasks/domain
import tasks/postgres as shared
import tasks/running/handler as running_handler
import tasks/running/postgres as running_postgres
import tasks/sql as cards
import tasks/submission

/// Whether the owner of a task reviews a finished attempt before it counts.
pub type Acceptance =
  domain.Acceptance

pub const needs_review = domain.NeedsReview

pub const no_review = domain.NoReview

/// What the owner did with an attempt.
pub type Answer {
  Accepted
  SentBack
  Unblocked
}

/// One claim of a task.
pub type Attempted {
  Attempted(
    claim_no: Int,
    worker_id: String,
    /// What a finished attempt produced.
    result: Option(String),
    /// What the owner wrote when sending it back.
    note: Option(String),
    /// Set if the note is one of the hub's own notices.
    note_code: Option(String),
    answer: Option(Answer),
    /// The name recorded for this attempt, never today's setting.
    model: Option(String),
    /// Only the opening turn of each gate belongs to this submission.
    verification_turn: Option(String),
    review_turn: Option(String),
  )
}

/// Changes who a `todo` or `ready` task is for and whether its result is
/// accepted by a person. `seen` is the `assignment_no` that the caller saw.
/// Values that the task already has are `Repeated`; else another number than
/// `seen` is `NotAllowed`, so that a late retry never undoes a newer assignment.
pub fn assign(
  store: tasks.Store,
  board_id board_id: String,
  task_id task_id: String,
  seen seen: Int,
  assignee assignee: Option(String),
  acceptance acceptance: Acceptance,
) -> Result(tasks.Outcome, tasks.Refusal) {
  assign_handler.handle(
    store.connection,
    store.journal,
    domain.Assignment(
      board_id:,
      task_id:,
      seen:,
      assignee:,
      acceptance:,
      seen_body: None,
    ),
  )
  |> tasks.answered(tasks.outcome)
}

/// For an assignment whose review policy depends on the card's body.
pub fn assign_if_current(
  store: tasks.Store,
  board_id board_id: String,
  task task: tasks.Task,
  seen seen: Int,
  assignee assignee: Option(String),
  acceptance acceptance: Acceptance,
) -> Result(tasks.Outcome, tasks.Refusal) {
  assign_handler.handle(
    store.connection,
    store.journal,
    domain.Assignment(
      board_id:,
      task_id: task.task_id,
      seen:,
      assignee:,
      acceptance:,
      seen_body: Some(task.body),
    ),
  )
  |> tasks.answered(tasks.outcome)
}

/// The claims of a task, oldest first.
pub fn attempts(
  store: tasks.Store,
  board_id board_id: String,
  task_id task_id: String,
) -> Result(List(Attempted), tasks.Refusal) {
  attempts_handler.handle(store.connection, board_id, task_id)
  |> tasks.answered(list.map(_, attempted))
}

/// Board and task ids of the `running` tasks of an assignee, all and the oldest
/// first, and the turn of each where only the end of that turn concerns it.
pub fn running(
  store: tasks.Store,
  assignee assignee: String,
  lease_seconds lease_seconds: Int,
) -> Result(List(#(String, String, Option(String))), tasks.Refusal) {
  running_handler.handle(store.connection, assignee, lease_seconds)
  |> tasks.answered(fn(found) { found })
}

/// Text alone never enables automatic review, even on an old creation retry.
pub fn with_review(
  db: pog.Connection,
  person: String,
  board: String,
  task: String,
  class: String,
  standing: Option(String),
  create: fn(tasks.Store) -> Result(tasks.Outcome, tasks.Refusal),
) -> Result(tasks.Outcome, tasks.Refusal) {
  use tx <- storage.transaction(db, tasks.failure)
  use outcome <- result.try(
    create(tasks.postgres_recorded(tx, audit.Person(person))),
  )
  case outcome {
    tasks.Repeated -> Ok(outcome)
    tasks.Applied -> {
      use _ <- result.try(
        shared.changed(sql.enable_review(tx, board, task, class))
        |> tasks.answered(fn(_) { Nil }),
      )
      case standing {
        None -> Ok(outcome)
        Some(standing) ->
          shared.changed(changes.bind_standing(tx, board, task, standing))
          |> tasks.answered(fn(_) { outcome })
      }
    }
  }
}

/// A new card whose creator chose that a person accepts the result.
pub fn with_person_check(
  db: pog.Connection,
  person: String,
  board: String,
  task: String,
  create: fn(tasks.Store) -> Result(tasks.Outcome, tasks.Refusal),
) -> Result(tasks.Outcome, tasks.Refusal) {
  use transaction <- storage.transaction(db, tasks.failure)
  use outcome <- result.try(
    create(tasks.postgres_recorded(transaction, audit.Person(person))),
  )
  case outcome {
    // The same card without the choice was another request.
    tasks.Repeated ->
      case person_checks(transaction, board, task) {
        Ok(False) -> Error(tasks.IdReused)
        Ok(True) -> Ok(outcome)
        Error(refusal) -> Error(refusal)
      }
    tasks.Applied ->
      shared.changed(choices.choose_person_check(transaction, board, task))
      |> tasks.answered(fn(_) { outcome })
  }
}

/// Whether the creator chose that. It never changes.
pub fn person_checks(
  db: pog.Connection,
  board: String,
  task: String,
) -> Result(Bool, tasks.Refusal) {
  shared.query(choices.person_checks(db, board, task))
  |> tasks.answered(fn(found) {
    list.any(found.rows, fn(row) { row.person_checks })
  })
}

pub fn pending_reviews(
  db: pog.Connection,
) -> Result(List(#(String, String)), tasks.Refusal) {
  shared.query(sql.pending_reviews(db))
  |> tasks.answered(fn(found) {
    list.map(found.rows, fn(row) { #(row.board_id, row.task_id) })
  })
}

pub type Review {
  Review(
    stopped: Option(String),
    class: String,
    verification: Option(#(String, String)),
    opening: Option(#(String, String)),
    turns: List(String),
    judges: Int,
    /// The pinned operation and its observed state, when linked. The operation
    /// of a standing change is empty until the first attempt completes it.
    change: Option(#(String, String)),
    standing: Option(String),
  )
}

pub fn review(
  db: pog.Connection,
  board: String,
  task: tasks.Task,
) -> Result(Review, tasks.Refusal) {
  use rows <- result.try(
    shared.query(sql.review_state(db, board, task.task_id, task.claim_no))
    |> tasks.answered(fn(found) { found.rows }),
  )
  case rows {
    [row] -> {
      let opening = case row.review_session, row.review_turn {
        Some(session), Some(turn) -> Some(#(session, turn))
        _, _ -> None
      }
      let verification = case row.verification_session, row.verification_turn {
        Some(session), Some(turn) -> Some(#(session, turn))
        _, _ -> None
      }
      Ok(
        Review(
          row.review_stop,
          row.review_class,
          verification,
          opening,
          row.turns,
          row.judges,
          case row.change_operation, row.change_standing {
            "", "" -> None
            operation, _ -> Some(#(operation, row.change_state))
          },
          case row.change_standing {
            "" -> None
            standing -> Some(standing)
          },
        ),
      )
    }
    _ -> Error(tasks.StaleClaim)
  }
}

pub type Stage {
  Verification
  IndependentReview
}

/// Only after checking every required answer, against this submission.
pub fn accept_review(
  store: tasks.Store,
  board: String,
  task: tasks.Task,
  submission: String,
  review: Review,
) -> Result(tasks.Outcome, tasks.Refusal) {
  let attempt = domain.Attempt(board, task.task_id, task.claim_no)
  let verification = option.map(review.verification, fn(pair) { pair.1 })
  let opening = option.map(review.opening, fn(pair) { pair.1 })
  let proof =
    submission.ReviewProof(task.body, submission, verification, opening)
  answer_handler.reviewed(
    store.connection,
    store.journal,
    store.tell,
    attempt,
    proof,
  )
  |> tasks.answered(tasks.outcome)
}

/// Called inside the automated inbox transaction.
pub fn bind_review(
  tx: pog.Connection,
  board: String,
  task: tasks.Task,
  stage: Stage,
  session: String,
  turn: String,
  submission: String,
) -> Result(Nil, tasks.Refusal) {
  let bind = case stage {
    Verification -> sql.bind_verification
    IndependentReview -> sql.bind_review
  }
  use count <- result.try(
    shared.query(bind(
      tx,
      board,
      task.task_id,
      task.claim_no,
      session,
      turn,
      submission,
    ))
    |> tasks.answered(fn(found) { found.count }),
  )
  case count {
    1 -> Ok(Nil)
    _ -> Error(tasks.StaleClaim)
  }
}

/// Record the stop only if the caller cancelled every current opening.
pub fn stop_review(
  db: pog.Connection,
  board: String,
  task: tasks.Task,
  seen: Review,
  reason: String,
) -> Result(Nil, tasks.Refusal) {
  use status <- result.try(case task.status {
    tasks.Review -> Ok("review")
    tasks.Ready -> Ok("ready")
    tasks.Running | tasks.Todo | tasks.Blocked | tasks.Done | tasks.Cancelled ->
      Error(tasks.NotAllowed)
  })
  let #(verification_session, verification_turn) =
    option.unwrap(seen.verification, #("", ""))
  let #(review_session, review_turn) = option.unwrap(seen.opening, #("", ""))
  use tx <- storage.transaction(db, tasks.failure)
  // A binder may commit while we wait. Only a separate statement after
  // the lock sees its claim changes at READ COMMITTED.
  use _ <- result.try(
    shared.query(cards.lock_task(tx, board, task.task_id))
    |> tasks.answered(fn(_) { Nil }),
  )
  use count <- result.try(
    shared.query(sql.stop_review(
      tx,
      board,
      task.task_id,
      task.claim_no,
      reason,
      status,
      verification_session,
      verification_turn,
      review_session,
      review_turn,
    ))
    |> tasks.answered(fn(found) { found.count }),
  )
  case count {
    1 -> Ok(Nil)
    _ -> Error(tasks.StaleClaim)
  }
}

/// The deferred starts and running attempts on the given boards.
pub const bound_attempts = running_postgres.bound_attempts

/// Irrevocably stop automatic work for these task, origin and starter triples.
pub const stop_attempts = running_postgres.stop_attempts

pub const attempt_stopped = running_postgres.attempt_stopped

fn attempted(row: attempted.Attempted) -> Attempted {
  Attempted(
    claim_no: row.claim_no,
    worker_id: row.worker_id,
    result: row.result,
    note: row.note,
    note_code: row.note_code,
    answer: option.map(row.answer, answer),
    model: row.model,
    verification_turn: row.verification_turn,
    review_turn: row.review_turn,
  )
}

@internal
pub fn answer(answer: domain.Answer) -> Answer {
  case answer {
    domain.Accepted -> Accepted
    domain.SentBack -> SentBack
    domain.Unblocked -> Unblocked
  }
}
