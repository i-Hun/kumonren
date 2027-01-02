//// Which team cards came to wait for a person.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import tasks/waiting/sql

/// `since` is the wait entry in Unix microseconds.
pub type Waiting {
  Waiting(
    task_id: String,
    board_id: String,
    blocked: Bool,
    starter: String,
    claim_no: Int,
    since: Int,
  )
}

/// The current unhandled waits, oldest first.
pub fn team_cards(
  database: pog.Connection,
) -> Result(List(Waiting), pog.QueryError) {
  use found <- result.map(sql.waiting_team_cards(database))
  use row <- list.map(found.rows)
  Waiting(
    task_id: row.task_id,
    board_id: row.board_id,
    blocked: row.status == "blocked",
    starter: row.starter,
    claim_no: row.claim_no,
    since: row.since,
  )
}

/// The title just before delivery, if the selected wait still needs notice.
pub fn current_title(
  database: pog.Connection,
  card: Waiting,
) -> Result(Option(String), pog.QueryError) {
  use found <- result.map(sql.current_wait_title(
    database,
    card.task_id,
    card.board_id,
    card.claim_no,
    card.since,
    card.starter,
  ))
  case found.rows {
    [row, ..] -> Some(row.title)
    [] -> None
  }
}

/// Mark only the wait that was sent. A late or repeated receipt changes nothing.
pub fn mark_handled(
  database: pog.Connection,
  card: Waiting,
) -> Result(Bool, pog.QueryError) {
  use marked <- result.map(
    storage.write(database, sql.mark_wait_handled(
      _,
      card.task_id,
      card.board_id,
      card.claim_no,
      card.since,
      card.starter,
    )),
  )
  marked.count == 1
}
