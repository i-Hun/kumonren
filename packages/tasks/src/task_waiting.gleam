//// Which team cards came to wait for a person.

import gleam/list
import gleam/result
import pog
import tasks/waiting/sql

/// `since` tells one wait of a card from its next one.
pub type Waiting {
  Waiting(
    task_id: String,
    board_id: String,
    title: String,
    blocked: Bool,
    starter: String,
    since: Int,
  )
}

/// Those of the last day, the oldest first.
pub fn team_cards(
  database: pog.Connection,
) -> Result(List(Waiting), pog.QueryError) {
  use found <- result.map(sql.waiting_team_cards(database))
  use row <- list.map(found.rows)
  Waiting(
    task_id: row.task_id,
    board_id: row.board_id,
    title: row.title,
    blocked: row.status == "blocked",
    starter: row.starter,
    since: row.since,
  )
}
