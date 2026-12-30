//// Slice: open the turn of a message, exactly once.

import gleam/result
import sessions/adapters.{type TurnStore}
import sessions/domain
import sessions/open_turn/postgres
import sessions/ports.{type StoreError}
import sessions/refusal.{type Refusal}

/// The caller chooses `turn_id`, so a repeat after a lost answer opens nothing
/// twice.
pub type Command {
  Command(turn_id: String, session_id: String, message_sequence: Int)
}

/// Opens the turn or leaves the message in the queue, when something is before
/// it.
pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(domain.Opened, Refusal) {
  use request <- result.try(
    domain.open(command.turn_id, command.session_id, command.message_sequence)
    |> result.map_error(refusal.Rejected),
  )
  case store.route {
    adapters.InboxOpen -> postgres.within(store.database, request)
    adapters.Default | adapters.ClaimRenewal(_) ->
      postgres.open(store.database, request)
  }
  |> result.map_error(store_refusal)
}

pub fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> refusal.TryAgain
    ports.StoreDefect(detail:) -> refusal.StoreDefect(detail)
    ports.StoreRefused(domain.UnknownMessage) -> refusal.UnknownMessage
    ports.StoreRefused(domain.TurnIdReused) -> refusal.TurnIdReused
    ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.UnknownTurn)
    | ports.StoreRefused(domain.UnknownSession)
    | ports.StoreRefused(domain.NotClaimed)
    | ports.StoreRefused(domain.ClaimLost)
    | ports.StoreRefused(domain.TurnFinished)
    | ports.StoreRefused(domain.TurnStopped)
    | ports.StoreRefused(domain.StopNotRequested)
    | ports.StoreRefused(domain.Retry) ->
      refusal.StoreDefect("unexpected refusal")
  }
}
