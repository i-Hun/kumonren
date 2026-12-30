//// Slice: an engine extends the lease of its claim.

import gleam/result
import sessions/adapters.{type TurnStore}
import sessions/domain
import sessions/refusal.{type Refusal}
import sessions/renew_claim/postgres

/// The request as it came; the new lease counts from now.
pub type Command {
  Command(turn_id: String, claim_number: Int, lease_seconds: Int)
}

/// A lost claim is refused. The engine then has to stop its work.
pub fn handle(store: TurnStore, command: Command) -> Result(Nil, Refusal) {
  use request <- result.try(
    domain.renew(command.turn_id, command.claim_number, command.lease_seconds)
    |> result.map_error(refusal.Rejected),
  )
  case store.route {
    adapters.ClaimRenewal(session_id) ->
      postgres.renew_within(store.database, session_id, request)
    adapters.Default | adapters.InboxOpen ->
      postgres.renew(store.database, request)
  }
  |> result.map_error(refusal.claimed_turn)
}
