//// Team card waits as read by the chat poller. Each test filters the public
//// database-wide read to its own board so other tests can keep their cards.

import gleam/list
import gleam/option.{None, Some}
import pog
import storage
import task_assignments
import task_comments
import task_endings
import task_plans
import task_threads.{type Run, Run}
import task_waiting.{type Waiting, Waiting}
import tasks
import tasks/database
import tasks/team_waiting/sql

const submitted = "Result"

fn team_board() -> String {
  "team/" <> database.fresh("team")
}

fn create(db: pog.Connection, board: String, agent_review: Bool) -> String {
  let task = database.fresh("card")
  let add = fn(store) {
    tasks.create(
      store,
      board_id: board,
      task_id: task,
      title: "Title",
      body: "Work",
      acceptance: task_assignments.needs_review,
      parents: [],
      assignee: Some("agent"),
    )
  }
  let assert Ok(tasks.Applied) = case agent_review {
    True ->
      task_assignments.with_review(
        db,
        "creator",
        board,
        task,
        "legacy",
        None,
        add,
      )
    False -> add(tasks.postgres(db))
  }
  task
}

fn start(
  db: pog.Connection,
  board: String,
  task: String,
  starter: String,
) -> Run {
  let assert Ok(run) = {
    use tx <- storage.transaction(db, tasks.failure)
    let assert Ok(lease) =
      tasks.claim(
        tasks.postgres(tx),
        board_id: board,
        task_id: task,
        worker_id: "agent/" <> starter,
        claim_key: database.fresh("claim"),
        ttl_seconds: 60,
        assignee: Some("agent"),
      )
    let run =
      Run(
        board,
        task,
        lease.claim_no,
        database.fresh("session"),
        database.fresh("turn"),
        starter,
      )
    let assert Ok(True) = task_threads.bind(tx, run)
    Ok(run)
  }
  run
}

fn waits(db: pog.Connection, board: String) -> List(Waiting) {
  let assert Ok(cards) = task_waiting.team_cards(db)
  list.filter(cards, fn(card) { card.board_id == board })
}

fn assert_wait(
  db: pog.Connection,
  card: Waiting,
  run: Run,
  title: String,
  blocked: Bool,
) -> Nil {
  assert card
    == Waiting(
      run.task,
      run.board,
      blocked,
      run.starter,
      run.claim_no,
      card.since,
    )
  assert task_waiting.current_title(db, card) == Ok(Some(title))
}

fn submit(
  db: pog.Connection,
  run: Run,
) -> Result(tasks.Outcome, tasks.Refusal) {
  task_threads.finish(
    tasks.postgres(db),
    run,
    run.claim_no,
    submitted,
    submitted,
  )
}

fn stop_review(db: pog.Connection, run: Run, handover: Bool) -> Nil {
  let card = database.get(tasks.postgres(db), run.board, run.task)
  let opened = {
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
  assert opened == Ok(Nil)
  assert waits(db, run.board) == []
  let assert Ok(review) = task_assignments.review(db, run.board, card)
  let reason = case handover {
    True -> "review: missing or invalid review evidence"
    False -> "review: budget exhausted"
  }
  assert task_assignments.stop_review(
      db,
      run.board,
      card,
      review,
      reason,
      to_person: handover,
    )
    == Ok(Nil)
  assert database.status(tasks.postgres(db), run.board, run.task)
    == tasks.Review
}

fn block(
  db: pog.Connection,
  run: Run,
  reason: tasks.BlockReason,
  note: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  tasks.block(
    tasks.postgres(db),
    run.board,
    run.task,
    run.claim_no,
    reason,
    note,
  )
}

fn correct(db: pog.Connection, run: Run, title: String) -> Nil {
  assert task_comments.correct(
      db,
      run.board,
      run.task,
      "editor",
      database.fresh("edit"),
      title,
      "Updated body",
      fn(_, _, _, _) { Ok(Nil) },
    )
    == Ok(tasks.Applied)
}

fn set_wait_age(db: pog.Connection, task: String, hours: String) -> Nil {
  let assert Ok(pog.Returned(count: 1, ..)) = sql.set_wait_age(db, task, hours)
  Nil
}

pub fn a_human_review_names_the_attempts_starter_and_reentry_names_the_next_test() -> Nil {
  use db <- database.with_db
  let board = team_board()
  let store = tasks.postgres(db)
  let task = create(db, board, False)
  assert waits(db, board) == []
  let first = start(db, board, task, "first-starter")
  assert waits(db, board) == []
  assert submit(db, first) == Ok(tasks.Applied)
  let assert [initial] = waits(db, board)
  assert_wait(db, initial, first, "Title", False)
  assert submit(db, first) == Ok(tasks.Repeated)
  assert waits(db, board) == [initial]

  assert tasks.send_back(store, board, task, first.claim_no, Some("Try again"))
    == Ok(tasks.Applied)
  assert waits(db, board) == []
  let next = start(db, board, task, "next-starter")
  assert submit(db, next) == Ok(tasks.Applied)
  let assert [second] = waits(db, board)
  assert_wait(db, second, next, "Title", False)
  assert second.since > initial.since
  assert tasks.accept(store, board, task, next.claim_no) == Ok(tasks.Applied)
  assert waits(db, board) == []
}

pub fn automatic_review_waits_and_holding_stops_are_not_human_waits_test() -> Nil {
  use db <- database.with_db
  let board = team_board()
  let run = start(db, board, create(db, board, True), "starter")
  assert submit(db, run) == Ok(tasks.Applied)
  assert database.status(tasks.postgres(db), board, run.task) == tasks.Review
  assert waits(db, board) == []
  stop_review(db, run, False)
  assert waits(db, board) == []
}

pub fn handing_review_to_a_person_opens_a_wait_without_changing_status_test() -> Nil {
  use db <- database.with_db
  let board = team_board()
  let run = start(db, board, create(db, board, True), "starter")
  assert submit(db, run) == Ok(tasks.Applied)
  assert waits(db, board) == []
  stop_review(db, run, True)
  let assert [waiting] = waits(db, board)
  assert_wait(db, waiting, run, "Title", False)
}

pub fn a_declared_block_only_waits_after_the_attempt_is_settled_test() -> Nil {
  use db <- database.with_db
  let board = team_board()
  let run = start(db, board, create(db, board, True), "starter")
  let reason = "The archive requires approval."
  assert task_endings.declare_blocked(
      db,
      board,
      run.task,
      run.claim_no,
      run.turn_id,
      reason,
    )
    == Ok(True)
  assert waits(db, board) == []
  // The Hub settles the recorded reason as NeedsInput on successful turn end.
  let assert Ok(Some(note)) =
    task_endings.declared_block(db, board, run.task, run.turn_id)
  assert block(db, run, tasks.NeedsInput, note) == Ok(tasks.Applied)
  let assert [waiting] = waits(db, board)
  assert_wait(db, waiting, run, "Title", True)
}

pub fn operator_stops_quarantine_restore_and_transient_failures_are_quiet_test() -> Nil {
  use db <- database.with_db
  let board = team_board()
  let store = tasks.postgres(db)
  let settle = fn(reason, notice) {
    let run = start(db, board, create(db, board, False), "starter")
    assert tasks.block_noticed(
        store,
        board,
        run.task,
        run.claim_no,
        reason,
        "Cannot continue",
        notice,
      )
      == Ok(tasks.Applied)
  }
  let run = start(db, board, create(db, board, False), "starter")
  assert tasks.release(store, board, run.task, run.claim_no)
    == Ok(tasks.Applied)
  settle(tasks.NeedsInput, Some(tasks.RunStopped))
  settle(tasks.NoAccess, Some(tasks.AgentQuarantined))
  // Represent a restore of this card only: the real restore holds every agent
  // card in the database, including cards owned by other tests.
  settle(tasks.NeedsInput, Some(tasks.HubNotice("restored")))
  settle(tasks.Transient, None)
  assert waits(db, board) == []
}

pub fn reviewing_a_project_part_is_quiet_but_reviewing_the_whole_project_is_not_test() -> Nil {
  use db <- database.with_db
  let board = team_board()
  let project = create(db, board, False)
  let part = create(db, board, False)
  let assert Ok(Nil) = task_plans.join(db, project, project, False)
  let assert Ok(Nil) = task_plans.join(db, part, project, False)
  assert submit(db, start(db, board, part, "starter")) == Ok(tasks.Applied)
  assert database.status(tasks.postgres(db), board, part) == tasks.Review
  assert waits(db, board) == []
  assert submit(db, start(db, board, project, "starter")) == Ok(tasks.Applied)
  let assert [waiting] = waits(db, board)
  assert waiting.task_id == project
}

pub fn a_personal_review_does_not_appear_in_team_waits_test() -> Nil {
  use db <- database.with_db
  let board = "person/" <> database.fresh("owner")
  let run = start(db, board, create(db, board, False), "starter")
  assert submit(db, run) == Ok(tasks.Applied)
  assert database.status(tasks.postgres(db), board, run.task) == tasks.Review
  assert waits(db, board) == []
}

pub fn correcting_a_block_does_not_renew_its_wait_but_reentering_does_test() -> Nil {
  use db <- database.with_db
  let board = team_board()
  let store = tasks.postgres(db)
  let run = start(db, board, create(db, board, False), "starter")
  let note = "Need access"
  assert block(db, run, tasks.NoAccess, note) == Ok(tasks.Applied)
  let assert [initial] = waits(db, board)
  correct(db, run, "Corrected")
  assert block(db, run, tasks.NoAccess, note) == Ok(tasks.Repeated)
  assert waits(db, board) == [initial]
  assert task_waiting.current_title(db, initial) == Ok(Some("Corrected"))

  assert tasks.unblock(store, board, run.task, run.claim_no)
    == Ok(tasks.Applied)
  assert waits(db, board) == []
  let next = start(db, board, run.task, "starter")
  assert block(db, next, tasks.NoAccess, note) == Ok(tasks.Applied)
  let assert [waiting] = waits(db, board)
  assert_wait(db, waiting, next, "Corrected", True)
  assert waiting.since > initial.since
}

pub fn legacy_review_stays_quiet_until_the_next_submission_test() -> Nil {
  use db <- database.with_db
  let board = team_board()
  let store = tasks.postgres(db)
  let run = start(db, board, create(db, board, False), "starter")
  assert submit(db, run) == Ok(tasks.Applied)
  set_wait_age(db, run.task, "")
  assert submit(db, run) == Ok(tasks.Repeated)
  assert waits(db, board) == []
  assert tasks.send_back(store, board, run.task, run.claim_no, None)
    == Ok(tasks.Applied)
  assert submit(db, start(db, board, run.task, "starter")) == Ok(tasks.Applied)
  let assert [waiting] = waits(db, board)
  assert waiting.task_id == run.task
}

pub fn editing_a_legacy_block_does_not_make_it_a_new_wait_test() -> Nil {
  use db <- database.with_db
  let board = team_board()
  let store = tasks.postgres(db)
  let run = start(db, board, create(db, board, False), "starter")
  assert block(db, run, tasks.NeedsInput, "Need approval") == Ok(tasks.Applied)
  set_wait_age(db, run.task, "")
  correct(db, run, "Corrected")
  assert waits(db, board) == []
  assert tasks.unblock(store, board, run.task, run.claim_no)
    == Ok(tasks.Applied)
  let next = start(db, board, run.task, "starter")
  assert block(db, next, tasks.NeedsInput, "Need approval") == Ok(tasks.Applied)
  let assert [waiting] = waits(db, board)
  assert_wait(db, waiting, next, "Corrected", True)
}

pub fn current_waits_past_25_hours_stay_in_the_read_test() -> Nil {
  use db <- database.with_db
  let board = team_board()
  let fresh = start(db, board, create(db, board, False), "starter")
  let old_review = start(db, board, create(db, board, False), "starter")
  let old_block = start(db, board, create(db, board, False), "starter")
  assert submit(db, fresh) == Ok(tasks.Applied)
  assert submit(db, old_review) == Ok(tasks.Applied)
  assert block(db, old_block, tasks.NeedsInput, "Need approval")
    == Ok(tasks.Applied)
  set_wait_age(db, fresh.task, "23")
  set_wait_age(db, old_review.task, "26")
  set_wait_age(db, old_block.task, "25")
  correct(db, old_block, "Edited after one day")
  let assert [review, blocked, recent] = waits(db, board)
  assert review.task_id == old_review.task
  assert blocked.task_id == old_block.task
  assert task_waiting.current_title(db, blocked)
    == Ok(Some("Edited after one day"))
  assert recent.task_id == fresh.task
}
