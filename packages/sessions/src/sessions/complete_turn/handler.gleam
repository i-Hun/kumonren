//// Slice: complete a claimed turn with an answer.

import gleam/result
import sessions/adapters.{type TurnStore}
import sessions/complete_turn/postgres
import sessions/domain
import sessions/refusal.{type Refusal}

/// The request as it came. `private_draft` may be empty, `answer` may not.
pub type Command {
  Command(
    turn_id: String,
    claim_number: Int,
    answer: String,
    private_draft: String,
  )
}

/// Ends the turn while the claim is live. A repeat with the same texts is no
/// error.
pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.Completed, Refusal) {
  use request <- result.try(
    domain.complete(
      command.turn_id,
      command.claim_number,
      command.answer,
      command.private_draft,
    )
    |> result.map_error(refusal.Rejected),
  )
  postgres.complete(store.database, store.pending, store.tell, request)
  |> result.map_error(refusal.claimed_turn)
}
