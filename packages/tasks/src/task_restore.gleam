//// What a restore from backup does to the cards. Refusals are those of `tasks`.

import gleam/result
import pog
import tasks
import tasks/postgres as shared
import tasks/restore/sql

const note =
  "Stopped by a restore from backup. Check what was done before starting it again."

/// Blocks every ready or running card of the agent and forgets the messages
/// that wait for a conversation. Gives the number of cards. Safe to repeat.
pub fn hold_agent_cards(
  database: pog.Connection,
) -> Result(Int, tasks.Refusal) {
  sql.hold_agent_cards(database, note)
  |> shared.query
  |> tasks.answered(fn(found) { found })
  |> result.map(fn(found) { found.count })
}
