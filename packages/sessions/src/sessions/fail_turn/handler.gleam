//// Slice: fail a claimed turn with a code.

import gleam/result
import sessions/adapters.{type TurnStore}
import sessions/domain
import sessions/fail_turn/postgres
import sessions/refusal.{type Refusal}

/// The request as it came. `code` is a short word, never a text of the model.
pub type Command {
  Command(turn_id: String, claim_number: Int, code: String)
}

/// Ends the turn while the claim is live. A repeat with the same code is no
/// error.
pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.Failed, Refusal) {
  use request <- result.try(
    domain.fail(command.turn_id, command.claim_number, command.code)
    |> result.map_error(refusal.Rejected),
  )
  postgres.fail(store.database, store.tell, request)
  |> result.map_error(refusal.claimed_turn)
}
