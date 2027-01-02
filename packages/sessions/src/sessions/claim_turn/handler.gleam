//// Slice: an engine claims the first turn in the queue that no engine holds.

import gleam/result
import sessions/adapters.{type TurnStore}
import sessions/claim_turn/postgres
import sessions/domain
import sessions/ports.{type StoreError}
import sessions/refusal.{type Refusal}

/// `claim_key` is new for every claim and stays the same for its repeats.
/// `sandboxes` says whether turns run in sandboxes, and in which.
pub type Command {
  Command(claim_key: String, lease_seconds: Int, sandboxes: domain.Sandboxes)
}

/// A busy sandbox gives `NothingToClaim`, as if no turn waited.
pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.Claimed, Refusal) {
  use request <- result.try(
    domain.claim(command.claim_key, command.lease_seconds, command.sandboxes)
    |> result.map_error(refusal.Rejected),
  )
  postgres.claim(
    store.database,
    turns_per_person: store.limit,
    people_only: store.people_only,
    request:,
  )
  |> result.try_recover(store_refusal)
}

/// A busy sandbox is no error: the engine finds nothing to claim.
pub fn store_refusal(error: StoreError) -> Result(domain.Claimed, Refusal) {
  case error {
    ports.StoreRefused(domain.SandboxBusy) -> Ok(domain.NothingToClaim)
    ports.StoreUnavailable | ports.StoreRefused(domain.Retry) ->
      Error(refusal.TryAgain)
    ports.StoreDefect(detail:) -> Error(refusal.StoreDefect(detail))
    ports.StoreRefused(domain.ClaimFinished) -> Error(refusal.ClaimFinished)
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.UnknownTurn)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.NotClaimed)
    | ports.StoreRefused(domain.ClaimLost)
    | ports.StoreRefused(domain.TurnFinished)
    | ports.StoreRefused(domain.TurnStopped)
    | ports.StoreRefused(domain.StopNotRequested) ->
      Error(refusal.StoreDefect("unexpected refusal"))
  }
}
