//// What the log holds about one target of a board.

import audit
import audit/list_actions/postgres as list_actions
import gleam/list
import gleam/result
import pog
import storage

/// Each entry with its second since 1970, the oldest first: at most the newest
/// 200.
pub fn read(
  database: pog.Connection,
  target target: String,
  board board: String,
) -> Result(List(#(audit.Action, Int)), storage.Failure) {
  use found <- result.map(list_actions.history(database, target, board))
  list.map(found, fn(recorded) {
    let #(_, action, at) = recorded
    #(audit.domain_action_to_public(action), at)
  })
}
