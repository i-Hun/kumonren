//// Slice: an engine claims the oldest turn that no engine holds.

import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}

pub type Command {
  Command(claim_key: String, lease_seconds: Int, per_session: Bool)
}

pub type Refusal {
  Rejected(domain.Invalid)
  ClaimFinished
  TryAgain
  StoreDefect(detail: String)
}

pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.Claimed, Refusal) {
  use request <- result.try(
    domain.claim(command.claim_key, command.lease_seconds, command.per_session)
    |> result.map_error(Rejected),
  )
  store.claim(request) |> result.try_recover(store_refusal)
}

/// A busy sandbox is no error: the engine finds nothing to claim.
fn store_refusal(error: StoreError) -> Result(domain.Claimed, Refusal) {
  case error {
    ports.StoreRefused(domain.SandboxBusy) -> Ok(domain.NothingToClaim)
    ports.StoreUnavailable | ports.StoreRefused(domain.Retry) -> Error(TryAgain)
    ports.StoreDefect(detail:) -> Error(StoreDefect(detail))
    ports.StoreRefused(domain.ClaimFinished) -> Error(ClaimFinished)
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.UnknownTurn)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.NotClaimed)
    | ports.StoreRefused(domain.ClaimLost)
    | ports.StoreRefused(domain.TurnFinished)
    | ports.StoreRefused(domain.TurnStopped)
    | ports.StoreRefused(domain.StopNotRequested) ->
      Error(StoreDefect("unexpected refusal"))
  }
}
