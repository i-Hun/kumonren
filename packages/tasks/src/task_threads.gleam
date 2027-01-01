//// A task's current turn and the address of each version sent into its inbox.
//// The caller locks the session first. Binding and delivery share the card
//// lock with comments, claims and the end of an attempt.

import audit
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import task_goals
import tasks
import tasks/claim/handler as claim_handler
import tasks/domain
import tasks/end_attempt/handler
import tasks/end_attempt/postgres as settlement
import tasks/postgres as shared
import tasks/sql as cards
import tasks/submission
import tasks/thread/sql

pub type Run {
  Run(
    board: String,
    task: String,
    claim_no: Int,
    session_id: String,
    turn_id: String,
    starter: String,
  )
}

/// Settlement must never take a fresh attempt: a release or new claim may
/// have won the lock after the caller saw the expired lease.
pub fn recover(
  store: tasks.Store,
  board: String,
  task: String,
  worker: String,
  previous: Int,
  ttl: Int,
  assignee: Option(String),
) -> Result(tasks.Lease, tasks.Refusal) {
  claim_handler.handle(
    store.connection,
    store.journal,
    domain.ClaimRequest(
      board,
      task,
      worker,
      shared.recovery_key(task, previous),
      ttl,
      assignee,
      recover: Some(previous),
    ),
  )
  |> tasks.answered(tasks.lease)
}

/// Only settlement can submit an original turn through a recovered lease.
/// Ordinary posts still require the exact live claim of the binding.
pub fn finish(
  store: tasks.Store,
  run: Run,
  claim_no: Int,
  result: String,
  text: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  let attempt = domain.Attempt(run.board, run.task, claim_no)
  let reply =
    submission.Reply(
      run.claim_no,
      run.session_id,
      run.turn_id,
      run.starter,
      text,
    )
  let submitted = submission.Submission(result, Some(reply))
  handler.handle(
    store.connection,
    store.journal,
    store.tell,
    attempt,
    domain.Finished,
    Some(submitted),
  )
  |> tasks.answered(tasks.outcome)
}

pub fn bind(tx: pog.Connection, run: Run) -> Result(Bool, tasks.Refusal) {
  use _ <- result.try(checked(cards.lock_task(tx, run.board, run.task)))
  use saved <- result.map(
    checked(sql.bind_run(
      tx,
      run.board,
      run.task,
      run.claim_no,
      run.session_id,
      run.turn_id,
      run.starter,
    )),
  )
  saved.count == 1
}

/// The session and exact automated opening have been checked by the caller.
/// An opening may move a live binding; only a claimed turn can recover one.
pub fn cycle(
  tx: pog.Connection,
  origin: Run,
  recover_seconds: Option(Int),
) -> Result(Option(Run), tasks.Refusal) {
  use #(card, current) <- result.try(
    shared.lock(tx, origin.board, origin.task)
    |> tasks.answered(fn(pair) { pair }),
  )
  use <- bool.guard(
    current.status != domain.Running || card.assignee != Some("agent"),
    Error(tasks.NotAllowed),
  )
  let attempt = domain.Attempt(origin.board, origin.task, current.claim_no)
  use bound <- result.try(
    settlement.binding(tx, attempt, origin.claim_no, origin.starter)
    |> tasks.answered(fn(bound) { bound }),
  )
  case bound {
    None -> Ok(None)
    Some(row) -> {
      use <- bool.guard(
        row.session_id != Some(origin.session_id),
        Error(tasks.NotAllowed),
      )
      case current.lease, recover_seconds {
        domain.WithinLease, _ ->
          move(tx, origin, row.claim_no, row.turn_id, current.claim_no, None)
        domain.AfterLease, None -> Ok(None)
        domain.AfterLease, Some(seconds) -> {
          use lease <- result.try(recover(
            tasks.postgres_recorded(tx, audit.Engine),
            origin.board,
            origin.task,
            "agent/" <> origin.starter <> "/" <> int.to_string(origin.claim_no),
            current.claim_no,
            seconds,
            card.assignee,
          ))
          move(tx, origin, row.claim_no, row.turn_id, lease.claim_no, None)
        }
      }
    }
  }
}

pub type ResumeKind {
  StoppedAttempt
  CompletedAttempt
}

/// With the ended session locked, take a fresh claim and transfer the exact
/// old binding. On refusal, the caller rolls back the entire transaction.
pub fn resume(
  tx: pog.Connection,
  previous: Run,
  next: String,
  seconds: Int,
  read: List(String),
  kind: ResumeKind,
) -> Result(Run, tasks.Refusal) {
  let Run(board, task, origin, session, turn, starter) = previous
  use #(card, current) <- result.try(
    shared.lock(tx, board, task) |> tasks.answered(fn(pair) { pair }),
  )
  use <- bool.guard(
    card.assignee != Some("agent")
      || card.assignment_no != 0
      || card.agent_review
      || card.parents != []
      || card.created_text_digest != None
      || card.body == ""
      || current.claim_no < origin,
    Error(tasks.NotAllowed),
  )
  use plan <- result.try(task_goals.plan(task_goals.postgres(tx), task))
  use <- bool.guard(plan != task_goals.classic(), Error(tasks.NotAllowed))
  let store = tasks.postgres_recorded(tx, audit.Engine)
  // A board pass may already have released the card. An expired lease is
  // closed by claim itself, including one that expires while we hold the lock.
  use _ <- result.try(case current.status {
    domain.Done | domain.Review if kind == CompletedAttempt ->
      reopen(tx, previous)
    domain.Blocked if kind == StoppedAttempt -> reopen(tx, previous)
    domain.Ready if kind == StoppedAttempt -> Ok(Nil)
    domain.Running if kind == StoppedAttempt ->
      tasks.release(store, board, task, current.claim_no)
      |> result.replace(Nil)
      |> result.try_recover(fn(refusal) {
        case refusal == tasks.StaleClaim {
          True -> Ok(Nil)
          False -> Error(refusal)
        }
      })
    domain.Todo
    | domain.Ready
    | domain.Running
    | domain.Blocked
    | domain.Review
    | domain.Done
    | domain.Cancelled -> Error(tasks.NotAllowed)
  })
  use lease <- result.try(tasks.claim(
    store,
    board,
    task,
    "agent/" <> starter <> "/" <> int.to_string(origin),
    shared.resume_key(task, current.claim_no),
    seconds,
    card.assignee,
  ))
  use _ <- result.try(case kind {
    StoppedAttempt -> Ok(Nil)
    CompletedAttempt -> {
      let claimed = lease.claim_no
      one(sql.keep_resume_model(tx, task, current.claim_no, claimed))
    }
  })
  let attempt = domain.Attempt(board, task, lease.claim_no)
  use bound <- result.try(
    settlement.binding(tx, attempt, origin, starter)
    |> tasks.answered(fn(bound) { bound }),
  )
  use row <- result.try(option.to_result(bound, tasks.NotAllowed))
  use <- bool.guard(
    row.session_id != Some(session) || row.turn_id != Some(turn),
    Error(tasks.StaleClaim),
  )
  use moved <- result.try(move(
    tx,
    Run(..previous, turn_id: next),
    row.claim_no,
    row.turn_id,
    lease.claim_no,
    Some(read),
  ))
  option.to_result(moved, tasks.StaleClaim)
}

fn reopen(tx: pog.Connection, run: Run) -> Result(Nil, tasks.Refusal) {
  let Run(board, task, _, session, turn, starter) = run
  one(sql.reopen(tx, board, task, session, turn, starter))
}

/// The card moved meanwhile unless this changed exactly one row.
fn one(
  outcome: Result(pog.Returned(a), pog.QueryError),
) -> Result(Nil, tasks.Refusal) {
  use changed <- result.try(checked(outcome))
  bool.guard(changed.count != 1, Error(tasks.StaleClaim), fn() { Ok(Nil) })
}

fn move(
  tx: pog.Connection,
  origin: Run,
  previous: Int,
  turn: Option(String),
  claim: Int,
  read: Option(List(String)),
) -> Result(Option(Run), tasks.Refusal) {
  use <- bool.guard(previous == claim && turn == Some(origin.turn_id), Ok(None))
  one(sql.move_run(
    tx,
    origin.task,
    previous,
    claim,
    origin.turn_id,
    read == None,
    option.unwrap(read, []),
  ))
  |> result.replace(Some(Run(..origin, claim_no: claim)))
}

/// A personal turn can work on several cards. The turn claim itself is checked
/// by sessions; a task that has been released or claimed again is never here.
pub fn active(
  db: pog.Connection,
  turn_id: String,
) -> Result(List(Run), tasks.Refusal) {
  use found <- result.map(checked(sql.active_runs(db, turn_id)))
  use row <- list.map(found.rows)
  Run(
    row.board_id,
    row.task_id,
    row.claim_no,
    row.session_id,
    row.turn_id,
    row.starter,
  )
}

pub fn current(
  db: pog.Connection,
  board: String,
  task: String,
) -> Result(Option(Run), tasks.Refusal) {
  use found <- result.map(checked(sql.current_run(db, board, task)))
  use row <- option.map(list.first(found.rows) |> option.from_result)
  Run(board, task, row.claim_no, row.session_id, row.turn_id, row.starter)
}

/// The conversations in which the agent worked on a task, the oldest first.
pub fn sessions_of(
  db: pog.Connection,
  board: String,
  task: String,
) -> Result(List(String), tasks.Refusal) {
  use found <- result.map(checked(sql.task_runs(db, board, task, "")))
  list.map(found.rows, fn(row) { row.session_id }) |> list.unique
}

/// The task of this board that a conversation worked on.
pub fn task_of(
  db: pog.Connection,
  board: String,
  session: String,
) -> Result(Option(String), tasks.Refusal) {
  use found <- result.map(checked(sql.task_runs(db, board, "", session)))
  list.first(found.rows)
  |> result.map(fn(row) { row.task_id })
  |> option.from_result
}

pub type Input {
  Input(id: String, version: Int, author: String, text: String)
}

/// Under the card lock send only versions not yet addressed to this attempt.
pub fn deliver(
  tx: pog.Connection,
  run: Run,
  send: fn(Input) -> Result(Option(Int), tasks.Refusal),
) -> Result(Nil, tasks.Refusal) {
  use found <- result.try(checked(sql.unsent(tx, run.task, run.claim_no)))
  use row <- list.try_each(found.rows)
  use sent <- result.try(
    send(Input(row.comment_id, row.version, row.author, row.body)),
  )
  case sent {
    None -> Ok(Nil)
    Some(sequence) ->
      checked(sql.address(
        tx,
        run.task,
        run.claim_no,
        row.comment_id,
        row.version,
        row.author,
        run.session_id,
        run.turn_id,
        sequence,
      ))
      |> result.replace(Nil)
  }
}

/// The inbox addresses of one person's comments on a card, all attempts.
pub fn comment_addresses(
  db: pog.Connection,
  task: String,
  author: String,
) -> Result(List(#(String, Int)), tasks.Refusal) {
  use found <- result.map(checked(sql.comment_addresses(db, task, author)))
  use row <- list.map(found.rows)
  #(row.session_id, row.sequence)
}

pub fn previous(
  tx: pog.Connection,
  run: Run,
  id: String,
) -> Result(Option(Int), tasks.Refusal) {
  use found <- result.map(checked(sql.previous(tx, run.task, run.claim_no, id)))
  list.first(found.rows)
  |> result.map(fn(row) { row.sequence })
  |> option.from_result
}

/// Current versions only. The sessions module determines which addresses were
/// consumed, from the same receipts that the engine's journal writes.
pub fn receipts(
  db: pog.Connection,
  task: String,
) -> Result(List(#(#(String, Int), #(String, Int))), tasks.Refusal) {
  use found <- result.map(checked(sql.receipts(db, task)))
  use row <- list.map(found.rows)
  #(#(row.session_id, row.sequence), #(row.comment_id, row.version))
}

fn checked(outcome: Result(a, pog.QueryError)) -> Result(a, tasks.Refusal) {
  shared.query(outcome) |> tasks.answered(fn(value) { value })
}
