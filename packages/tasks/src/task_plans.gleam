//// Projects of a personal board: which cards are parts of which project, and
//// whether a plan still waits for the person to start it.

import audit
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import tasks
import tasks/checks
import tasks/domain
import tasks/plans/sql
import tasks/ports
import tasks/postgres as shared

/// `project` is the card itself for the project card.
pub type Membership {
  Membership(project: String, held: Bool)
}

pub type Held {
  Held(project: String, title: String, cards: List(String))
}

fn checked(value: Result(a, ports.StoreError)) -> Result(a, tasks.Refusal) {
  tasks.answered(value, fn(found) { found })
}

fn query(
  value: Result(pog.Returned(a), pog.QueryError),
) -> Result(List(a), tasks.Refusal) {
  checked(shared.query(value)) |> result.map(fn(found) { found.rows })
}

pub fn join(
  tx: pog.Connection,
  task: String,
  project: String,
  held: Bool,
) -> Result(Nil, tasks.Refusal) {
  query(sql.join_plan(tx, task, project, held)) |> result.replace(Nil)
}

pub fn membership(
  db: pog.Connection,
  board: String,
  task: String,
) -> Result(Option(Membership), tasks.Refusal) {
  use rows <- result.map(query(sql.membership(db, board, task)))
  case rows {
    [row, ..] -> Some(Membership(row.project_id, row.held))
    [] -> None
  }
}

pub fn report_like(
  tx: pog.Connection,
  task: String,
  project: String,
) -> Result(Nil, tasks.Refusal) {
  query(sql.copy_origin(tx, task, project)) |> result.replace(Nil)
}

/// The plans that wait for their start, oldest first.
pub fn held(
  db: pog.Connection,
  board: String,
) -> Result(List(Held), tasks.Refusal) {
  use rows <- result.map(query(sql.held_cards(db, board)))
  list.chunk(rows, fn(row) { row.project_id })
  |> list.filter_map(fn(group) {
    case group {
      [first, ..] ->
        Ok(Held(
          first.project_id,
          first.title,
          list.map(group, fn(row) { row.task_id }),
        ))
      [] -> Error(Nil)
    }
  })
}

/// Starting a plan that has started changes nothing. The board is held, so a
/// discard at the same moment sees either the whole plan held or none of it.
pub fn start(
  db: pog.Connection,
  board: String,
  project: String,
) -> Result(Nil, tasks.Refusal) {
  start_noted(db, board, project, fn(_, _) { Ok(Nil) })
}

/// As `start`. `note` gets the cards that waited, in the same transaction.
pub fn start_noted(
  db: pog.Connection,
  board: String,
  project: String,
  note: fn(pog.Connection, List(String)) -> Result(Nil, tasks.Refusal),
) -> Result(Nil, tasks.Refusal) {
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use _ <- result.try(checked(shared.lock_board(tx, board)))
  use plans <- result.try(held(tx, board))
  case list.find(plans, fn(plan) { plan.project == project }) {
    Error(Nil) -> Ok(Nil)
    Ok(plan) -> {
      use _ <- result.try(note(tx, plan.cards))
      release(tx, board, project)
    }
  }
}

/// Start only the plans still holding the same cards as the offer. In
/// particular a stale offer to start a plan cannot release later additions.
pub fn start_offered(
  db: pog.Connection,
  board: String,
  offered: List(Held),
  note: fn(pog.Connection, Held) -> Result(Nil, tasks.Refusal),
) -> Result(List(String), tasks.Refusal) {
  use <- bool.guard(offered == [], Ok([]))
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use _ <- result.try(checked(shared.lock_board(tx, board)))
  use held <- result.try(held(tx, board))
  let current =
    dict.from_list(list.map(held, fn(plan) { #(plan.project, plan.cards) }))
  list.try_fold(offered, [], fn(started, plan) {
    use <- bool.guard(
      dict.get(current, plan.project) != Ok(plan.cards),
      Ok(started),
    )
    use _ <- result.try(note(tx, plan))
    use _ <- result.map(release(tx, board, plan.project))
    list.append(plan.cards, started)
  })
}

fn release(
  tx: pog.Connection,
  board: String,
  project: String,
) -> Result(Nil, tasks.Refusal) {
  query(sql.release_plan(tx, board, project)) |> result.replace(Nil)
}

/// Cancels every card of a plan that has not started. Cards that wait in a
/// running plan leave it, so that it can end. One transaction, so that
/// no card of a discarded plan can start while the others are cancelled.
pub fn discard(
  db: pog.Connection,
  board: String,
  project: String,
  person: String,
) -> Result(Nil, tasks.Refusal) {
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use _ <- result.try(checked(shared.lock_board(tx, board)))
  use plans <- result.try(held(tx, board))
  case list.find(plans, fn(plan) { plan.project == project }) {
    Error(Nil) -> Ok(Nil)
    Ok(plan) -> {
      let store = tasks.postgres_recorded(tx, audit.Person(person))
      use _ <- result.try(
        list.try_each(plan.cards, fn(card) { tasks.cancel(store, board, card) }),
      )
      let added = case list.contains(plan.cards, project) {
        True -> []
        False -> plan.cards
      }
      use _ <- result.try(
        list.try_each(added, fn(card) {
          tasks.unlink(store, board, card, project)
        }),
      )
      release(tx, board, project)
    }
  }
}

/// Whether a new plan of the board waits for its start.
pub fn asks(db: pog.Connection, board: String) -> Result(Bool, tasks.Refusal) {
  use rows <- result.map(query(sql.read_ask(db, board)))
  case rows {
    [row, ..] -> row.ask
    [] -> True
  }
}

pub fn set_asks(
  db: pog.Connection,
  board: String,
  ask: Bool,
) -> Result(Nil, tasks.Refusal) {
  query(sql.set_ask(db, board, ask)) |> result.replace(Nil)
}

/// How far a card is, as far as a change of its plan asks.
pub type Progress {
  /// No attempt yet: its plan may change.
  Untried
  /// The last attempt is blocked: it may only be dropped.
  Failed
  /// It runs, waits for a review, or came back after an attempt.
  Tried
  Finished
  Cancelled
}

/// Holds the board and the card until the transaction ends, and reads the card
/// under that lock. An attempt can end without the board, so what was read
/// before may be old.
pub fn lock_progress(
  tx: pog.Connection,
  board: String,
  task: String,
) -> Result(Progress, tasks.Refusal) {
  use _ <- result.try(checked(shared.rule(checks.check_task(board, task))))
  use _ <- result.try(checked(shared.lock_board(tx, board)))
  use #(_, current) <- result.map(checked(shared.lock(tx, board, task)))
  case current.status {
    domain.Todo | domain.Ready if current.claim_no == 0 -> Untried
    domain.Todo | domain.Ready | domain.Running | domain.Review -> Tried
    domain.Blocked -> Failed
    domain.Done -> Finished
    domain.Cancelled -> Cancelled
  }
}
