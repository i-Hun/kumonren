//// Slice: an engine claims the oldest turn that no engine holds.

import gleam/option.{type Option}
import gleam/result
import sessions/domain
import sessions/ports.{type StoreError, type TurnStore}

pub type Command {
  Command(claim_key: String, lease_seconds: Int, sandbox: Option(String))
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
    domain.claim(command.claim_key, command.lease_seconds, command.sandbox)
    |> result.map_error(Rejected),
  )
  case store.claim(request) {
    Error(ports.StoreRefused(domain.SandboxBusy)) -> Ok(domain.NothingToClaim)
    result -> result.map_error(result, store_refusal)
  }
}

fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> StoreDefect(detail)
    ports.StoreRefused(domain.Retry) -> TryAgain
    ports.StoreRefused(domain.ClaimFinished) -> ClaimFinished
    ports.StoreRefused(_) -> StoreDefect("unexpected refusal")
  }
}
