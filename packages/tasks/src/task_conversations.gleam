//// Which conversations the agent worked on cards in.

import gleam/list
import gleam/result
import pog
import tasks
import tasks/postgres as shared
import tasks/thread/sql

/// Whether the agent has worked on a card in this conversation.
pub fn ran_card(
  db: pog.Connection,
  session: String,
) -> Result(Bool, tasks.Refusal) {
  use found <- result.map(
    tasks.answered(shared.query(sql.ran_card(db, session)), fn(found) { found }),
  )
  list.any(found.rows, fn(row) { row.ran })
}
