//// A personal card that waits for somebody, and the conversation that created
//// it. Only codes and digests are kept, never text of a card.

import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import tasks
import tasks/persistence
import tasks/postgres as shared
import tasks/stuck/sql

/// The conversation that the card reports to. None for a card that a person
/// added, or whose conversation was erased.
pub fn origin_of(
  db: pog.Connection,
  board: String,
  task: String,
) -> Result(Option(String), tasks.Refusal) {
  use rows <- result.map(query(sql.origin_of(db, board, task)))
  case rows {
    [row] -> Some(row.session_id)
    _ -> None
  }
}

/// A current wait of an agent-owned card. A question still needs to be
/// matched with an open question from its turn.
pub type Wait {
  Idea
  Blocked(note: String)
  Question(turn: String)
  Review
}

pub type WaitingCard {
  WaitingCard(task: String, origin: String, claim_no: Int, wait: Wait)
}

pub fn waiting_cards(
  db: pog.Connection,
  board: String,
) -> Result(List(WaitingCard), tasks.Refusal) {
  use rows <- result.try(query(sql.waiting_cards(db, board)))
  use row <- list.try_map(rows)
  use wait <- result.map(case row.event {
    "idea" -> Ok(Idea)
    "blocked" -> Ok(Blocked(row.note))
    "question" -> Ok(Question(row.turn_id))
    "review" -> Ok(Review)
    _ -> Error(tasks.Failed("unknown kind of waiting card"))
  })
  WaitingCard(row.task_id, row.session_id, row.claim_no, wait)
}

/// The comment and the inputs to comparing the reason with earlier handoffs.
pub type WaitingDetails =
  sql.WaitingDetailsRow

pub fn waiting_details(
  db: pog.Connection,
  board: String,
  cards: List(#(String, String)),
) -> Result(Dict(String, WaitingDetails), tasks.Refusal) {
  use <- bool.guard(cards == [], Ok(dict.new()))
  let #(tasks, questions) = list.unzip(cards)
  use rows <- result.map(
    query(sql.waiting_details(db, board, tasks, questions)),
  )
  dict.from_list(list.map(rows, fn(row) { #(row.task_id, row) }))
}

/// The originating conversations of these cards of the board.
pub fn origins(
  db: pog.Connection,
  board: String,
  cards: List(String),
) -> Result(Dict(String, String), tasks.Refusal) {
  use <- bool.guard(cards == [], Ok(dict.new()))
  use rows <- result.map(query(sql.waiting_origins(db, board, cards)))
  dict.from_list(list.map(rows, fn(row) { #(row.task_id, row.session_id) }))
}

/// The edges between conversations reached by following these origins.
pub fn origin_links(
  db: pog.Connection,
  board: String,
  sessions: List(String),
) -> Result(Dict(String, String), tasks.Refusal) {
  use <- bool.guard(sessions == [], Ok(dict.new()))
  use rows <- result.map(query(sql.origin_links(db, board, sessions)))
  dict.from_list(list.map(rows, fn(row) { #(row.session_id, row.origin) }))
}

pub type Offer {
  Offer(card: WaitingCard, comment: String)
}

/// Queue the offers that still name the current wait. Return only new notices.
pub fn queue_offers(
  db: pog.Connection,
  board: String,
  offers: List(Offer),
) -> Result(List(String), tasks.Refusal) {
  use <- bool.guard(offers == [], Ok([]))
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use _ <- result.try(
    tasks.answered(shared.lock_board(tx, board), fn(locked) { locked }),
  )
  use rows <- result.map(
    query(sql.queue_waiting(
      tx,
      board,
      list.map(offers, fn(offer) { offer.card.task }),
      list.map(offers, fn(offer) { offer.card.claim_no }),
      list.map(offers, fn(offer) {
        case offer.card.wait {
          Idea -> "idea"
          Blocked(_) -> "blocked"
          Question(_) -> "question"
          Review -> "review"
        }
      }),
      list.map(offers, fn(offer) { offer.comment }),
      list.map(offers, fn(offer) { offer.card.origin }),
    )),
  )
  list.map(rows, fn(row) { row.task_id })
}

/// `this_one`: this block or question was handed to the agent. `same_reason`:
/// one with this reason was.
pub type Handed {
  Handed(this_one: Bool, same_reason: Bool)
}

/// `comment` is the question on the card, empty for a block.
pub fn handed(
  db: pog.Connection,
  task: String,
  claim_no: Int,
  comment: String,
  reason: String,
) -> Result(Handed, tasks.Refusal) {
  use rows <- result.map(
    query(sql.read_handed(db, task, claim_no, comment, reason)),
  )
  case rows {
    [row] -> Handed(row.this_one, row.same_reason)
    _ -> Handed(False, False)
  }
}

/// Whether the event of a queued notice was handed over already: the offer may
/// queue it again while a pass delivers it.
pub fn notice_handed(
  db: pog.Connection,
  notice: Int,
) -> Result(Bool, tasks.Refusal) {
  use rows <- result.map(query(sql.notice_handed(db, notice)))
  case rows {
    [row] -> row.handed
    _ -> False
  }
}

/// Commits with the message that hands the card over.
pub fn hand_over(
  tx: pog.Connection,
  task: String,
  claim_no: Int,
  comment: String,
  reason: String,
) -> Result(Nil, storage.Failure) {
  sql.hand_over(tx, task, claim_no, comment, reason)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// Queues a card for the conversation that created it. False when it is queued
/// already, or no conversation created it.
pub fn notify(
  db: pog.Connection,
  task: String,
  claim_no: Int,
  event: String,
  comment: String,
) -> Result(Bool, tasks.Refusal) {
  sql.add_notice(db, task, claim_no, event, comment)
  |> shared.query
  |> tasks.answered(fn(saved) { saved.count == 1 })
}

/// Queues a new rough idea, the assignee `draft`, for its conversation. Whether
/// somebody works it out is decided when the notice is read.
pub fn noted_idea(
  db: pog.Connection,
  task: String,
  assignee: Option(String),
) -> Result(Nil, tasks.Refusal) {
  case assignee {
    Some("draft") -> notify(db, task, 0, "idea", "") |> result.replace(Nil)
    Some(_) | None -> Ok(Nil)
  }
}

/// One decision of the agent, and the key of the call that made it.
pub type Decision {
  Decision(code: String, request_key: String)
}

/// What the agent has decided about the card, the oldest first.
pub fn tried(
  db: pog.Connection,
  task: String,
) -> Result(List(Decision), tasks.Refusal) {
  use rows <- result.map(query(sql.list_tried(db, task)))
  list.map(rows, fn(row) { Decision(row.decision, row.request_key) })
}

/// Keeps a decision and shows it in the history of the card, in the
/// transaction that carries it out.
pub fn decided(
  tx: pog.Connection,
  board: String,
  task: String,
  decision: String,
  request_key: String,
) -> Result(Nil, tasks.Refusal) {
  use _ <- result.try(query(sql.add_tried(tx, task, decision, request_key)))
  noted(tx, board, task, decision)
}

/// Shows a decision in the history of the card without counting it as tried
/// on a stuck card, in the transaction that carries it out.
pub fn noted(
  tx: pog.Connection,
  board: String,
  task: String,
  decision: String,
) -> Result(Nil, tasks.Refusal) {
  shared.record_facts(
    tx,
    persistence.Recorded(audit.Engine),
    "task.agent_decision",
    board,
    task,
    [#("decision", audit.Code(decision))],
  )
  |> tasks.answered(fn(done) { done })
}

fn query(
  returned: Result(pog.Returned(a), pog.QueryError),
) -> Result(List(a), tasks.Refusal) {
  returned
  |> shared.query
  |> tasks.answered(fn(found) { found.rows })
}
