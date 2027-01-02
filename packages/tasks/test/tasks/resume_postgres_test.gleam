import gleam/list
import gleam/option.{None, Some}
import gleam/result
import pog
import storage
import task_acceptance
import task_assignments
import task_priority
import task_threads.{type Run, Run}
import tasks
import tasks/database

fn started(db: pog.Connection) -> Run {
  start(db, False)
}

fn start(db: pog.Connection, agent_review: Bool) -> Run {
  let store = tasks.postgres(db)
  let board = "team/" <> database.fresh("team")
  let task = database.fresh("part")
  let acceptance = case agent_review {
    True -> task_assignments.needs_review
    False -> task_assignments.no_review
  }
  let create = fn(store) {
    tasks.create_card(
      store,
      board,
      task,
      "Part",
      "Work",
      acceptance,
      [],
      Some("agent"),
      model: Some("swift"),
      chat_model: None,
      priority: task_priority.normal,
    )
  }
  let assert Ok(tasks.Applied) = case agent_review {
    True ->
      task_assignments.with_review(
        db,
        "ann",
        board,
        task,
        "legacy",
        None,
        create,
      )
    False -> create(store)
  }
  let assert Ok(lease) =
    tasks.claim(
      store,
      board,
      task,
      "agent/ann",
      database.fresh("key"),
      60,
      Some("agent"),
    )
  let run =
    Run(
      board,
      task,
      lease.claim_no,
      database.fresh("session"),
      database.fresh("turn"),
      "ann",
    )
  let assert Ok(True) =
    storage.transaction(db, tasks.failure, task_threads.bind(_, run))
  run
}

fn resume(
  db: pog.Connection,
  previous: Run,
  next: String,
) -> Result(Run, tasks.Refusal) {
  use tx <- storage.transaction(db, tasks.failure)
  task_threads.resume(tx, previous, next, 60, [], task_threads.StoppedAttempt)
}

pub fn a_released_part_can_finish_only_from_its_new_turn_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let first = started(db)
  let Run(board, task, claim, _, _, _) = first
  let assert Ok(tasks.Applied) = tasks.release(store, board, task, claim)
  let next = database.fresh("turn")
  let assert Ok(run) = resume(db, first, next)
  assert run == Run(..first, claim_no: claim + 1, turn_id: next)
  assert task_threads.active(db, first.turn_id) == Ok([])
  assert task_threads.active(db, next) == Ok([run])
  assert tasks.release(store, board, task, claim) == Ok(tasks.Repeated)
  assert task_threads.finish(store, first, run.claim_no, "Late", "Late")
    == Error(tasks.NotAllowed)
  assert task_threads.current(db, board, task) == Ok(Some(run))
  let origin = Run(..first, turn_id: next)
  assert task_threads.finish(store, origin, run.claim_no, "Done", "Done")
    == Ok(tasks.Applied)
  assert database.status(store, board, task) == tasks.Done
}

pub fn only_a_stopped_part_that_its_owner_left_alone_resumes_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let blocked = fn(notice) {
    let run = started(db)
    let assert Ok(tasks.Applied) =
      tasks.block_noticed(
        store,
        run.board,
        run.task,
        run.claim_no,
        tasks.NeedsInput,
        "Stopped",
        notice,
      )
    run
  }
  let failed = blocked(None)
  assert resume(db, failed, database.fresh("turn")) == Error(tasks.StaleClaim)
  assert database.status(store, failed.board, failed.task) == tasks.Blocked
  let stopped = blocked(Some(tasks.RunStopped))
  let next = database.fresh("turn")
  let assert Ok(run) = resume(db, stopped, next)
  assert run == Run(..stopped, claim_no: stopped.claim_no + 1, turn_id: next)
  let card = database.get(store, run.board, run.task)
  assert #(card.status, card.block) == #(tasks.Running, None)
  let origin = Run(..stopped, turn_id: next)
  assert task_threads.finish(store, origin, run.claim_no, "Done", "Done")
    == Ok(tasks.Applied)
}

/// An accepted result is the word of a person: of an acceptance and a resume at
/// the same moment only one counts.
pub fn a_result_in_review_is_resumed_or_accepted_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let in_review = fn() {
    let run = started(db)
    let assert Ok(Nil) = {
      use tx <- storage.transaction(db, tasks.failure)
      task_acceptance.require_person(tx, run.board, run.task)
      |> result.replace(Nil)
    }
    let assert Ok(_) =
      task_threads.finish(store, run, run.claim_no, "Result", "Result")
    assert database.status(store, run.board, run.task) == tasks.Review
    run
  }
  let accept = fn(run: Run) {
    tasks.accept(
      store,
      board_id: run.board,
      task_id: run.task,
      claim_no: run.claim_no,
    )
  }
  let assert Ok(_) = complete(db, in_review())
  let accepted = in_review()
  let assert Ok(_) = accept(accepted)
  assert complete(db, accepted) == Error(tasks.StaleClaim)
  assert database.status(store, accepted.board, accepted.task) == tasks.Done
  use _ <- list.each([1, 2, 3, 4, 5])
  let run = in_review()
  let assert [by_person, by_lead] =
    database.at_once([
      fn() { accept(run) |> result.replace(Nil) },
      fn() { complete(db, run) |> result.replace(Nil) },
    ])
  case by_lead {
    Ok(Nil) -> {
      assert by_person == Error(tasks.StaleClaim)
      assert database.status(store, run.board, run.task) == tasks.Running
    }
    Error(reason) -> {
      assert #(by_person, reason) == #(Ok(Nil), tasks.StaleClaim)
      assert database.status(store, run.board, run.task) == tasks.Done
    }
  }
}

const submitted = "Result"

fn submitted_for_agent_review(
  db: pog.Connection,
) -> #(Run, tasks.Task, task_assignments.Review) {
  let store = tasks.postgres(db)
  let run = start(db, True)
  let assert Ok(tasks.Applied) =
    task_threads.finish(store, run, run.claim_no, submitted, submitted)
  let card = database.get(store, run.board, run.task)
  let assert Ok(Nil) = {
    use tx <- storage.transaction(db, tasks.failure)
    task_assignments.bind_review(
      tx,
      run.board,
      card,
      task_assignments.IndependentReview,
      database.fresh("review-session"),
      database.fresh("review-turn"),
      submitted,
    )
  }
  let assert Ok(review) = task_assignments.review(db, run.board, card)
  #(run, card, review)
}

pub fn valid_review_proof_cannot_accept_a_held_card_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let #(run, card, review) = submitted_for_agent_review(db)
  let assert Ok(Nil) =
    task_assignments.stop_review(
      db,
      run.board,
      card,
      review,
      "review: budget exhausted",
      to_person: False,
    )
  assert task_assignments.accept_review(
      store,
      run.board,
      card,
      submitted,
      review,
    )
    == Error(tasks.NotAllowed)
  assert database.status(store, run.board, run.task) == tasks.Review
}

pub fn reopening_a_handed_over_card_restores_agent_review_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let #(run, card, review) = submitted_for_agent_review(db)
  let assert Ok(Nil) =
    task_assignments.stop_review(
      db,
      run.board,
      card,
      review,
      "review: missing or invalid review evidence",
      to_person: True,
    )
  let assert Ok(next) = complete(db, run)
  let origin = Run(..run, turn_id: next.turn_id)
  let assert Ok(tasks.Applied) =
    task_threads.finish(
      store,
      origin,
      next.claim_no,
      "New result",
      "New result",
    )
  let card = database.get(store, run.board, run.task)
  assert card.status == tasks.Review
  assert card.agent_review
  let assert Ok(review) = task_assignments.review(db, run.board, card)
  assert review.stopped == None
}

fn complete(db: pog.Connection, run: Run) -> Result(Run, tasks.Refusal) {
  use tx <- storage.transaction(db, tasks.failure)
  let next = database.fresh("turn")
  task_threads.resume(tx, run, next, 60, [], task_threads.CompletedAttempt)
}

pub fn a_slow_settler_cannot_release_a_continuation_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let first = started(db)
  let Run(board, task, claim, _, _, _) = first
  let next = database.fresh("turn")
  let assert [Ok(_), Ok(_)] =
    database.at_once([
      fn() { tasks.release(store, board, task, claim) },
      fn() {
        case resume(db, first, next) {
          Ok(_) -> Ok(tasks.Applied)
          Error(reason) -> Error(reason)
        }
      },
    ])
  let assert Ok(Some(now)) = task_threads.current(db, board, task)
  assert now.turn_id == next && now.claim_no == claim + 1
  assert resume(db, first, database.fresh("stale")) == Error(tasks.StaleClaim)
  assert task_threads.current(db, board, task) == Ok(Some(now))
  database.expire(db, task)
  let last = database.fresh("last")
  let assert Ok(final) = resume(db, Run(..first, turn_id: next), last)
  assert task_threads.finish(
      store,
      Run(..first, turn_id: last),
      final.claim_no,
      "Done",
      "Done",
    )
    == Ok(tasks.Applied)
}

pub fn a_cancelled_or_reassigned_card_stays_with_the_board_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let first = started(db)
  let Run(board, task, claim, _, _, _) = first
  let assert Ok(_) = tasks.release(store, board, task, claim)
  let assign = fn(seen, to) {
    database.assign(store, board, task, seen, to, task_assignments.no_review)
  }
  let assert Ok(_) = assign(0, None)
  let assert Ok(_) = assign(1, Some("agent"))
  assert resume(db, first, database.fresh("turn")) == Error(tasks.NotAllowed)
  assert database.status(store, board, task) == tasks.Ready
  let cancelled = started(db)
  let assert Ok(_) = tasks.cancel(store, cancelled.board, cancelled.task)
  assert resume(db, cancelled, database.fresh("turn"))
    == Error(tasks.NotAllowed)
  assert database.status(store, cancelled.board, cancelled.task)
    == tasks.Cancelled
}

pub fn recovery_of_an_expired_attempt_cannot_take_the_resumed_lease_test() -> Nil {
  use db <- database.with_db
  let first = started(db)
  let store = tasks.postgres(db)
  let Run(board, task, previous, _, _, _) = first
  database.expire(db, task)
  let assert Ok(next) = resume(db, first, database.fresh("next"))
  database.expire(db, task)
  let recover = fn(claim) {
    task_threads.recover(
      store,
      board,
      task,
      "agent/ann/1",
      claim,
      60,
      Some("agent"),
    )
  }
  assert recover(previous) == Error(tasks.StaleClaim)
  let assert Ok(tasks.Lease(current, _)) = recover(next.claim_no)
  assert current == next.claim_no + 1
  let assert Ok(tasks.Lease(replayed, _)) = recover(next.claim_no)
  assert replayed == current
  let origin = Run(..first, turn_id: next.turn_id)
  assert task_threads.finish(store, origin, current, "Current", "Current")
    == Ok(tasks.Applied)
}

pub fn an_intervening_claim_from_the_same_person_breaks_the_chain_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let first = started(db)
  let Run(board, task, claim, _, _, _) = first
  let assert Ok(_) = tasks.release(store, board, task, claim)
  let assert Ok(lease) =
    tasks.claim(
      store,
      board,
      task,
      "agent/ann/1",
      database.fresh("unrelated"),
      60,
      Some("agent"),
    )
  assert resume(db, first, database.fresh("turn")) == Error(tasks.NotAllowed)
  assert database.get(store, board, task).claim_no == lease.claim_no
  assert database.status(store, board, task) == tasks.Running
}
