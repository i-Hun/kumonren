//// Slice: read a session with its messages and turns.

import gleam/option.{type Option}
import gleam/result
import pog.{type Connection} as _
import sessions/adapters.{type TurnStore}
import sessions/domain
import sessions/ports.{type StoreError}
import sessions/read_session/postgres
import sessions/refusal.{type Refusal}

/// The session as it was asked for; `handle` checks the id.
pub type Command {
  Command(session_id: String)
}

/// All messages with their turns, in the order of the messages. The caller
/// checks who may see them.
pub fn handle(
  store: TurnStore,
  command: Command,
) -> Result(List(domain.Entry), Refusal) {
  use request <- result.try(
    domain.read(command.session_id) |> result.map_error(refusal.Rejected),
  )
  postgres.read(store.database, request) |> result.map_error(store_refusal)
}

/// One message with its turn. `None` for a message that is not there.
pub fn message(
  database: Connection,
  command: Command,
  sequence: Int,
) -> Result(Option(domain.Entry), Refusal) {
  use request <- result.try(
    domain.read(command.session_id) |> result.map_error(refusal.Rejected),
  )
  postgres.message(database, request, sequence)
  |> result.map_error(store_refusal)
}

/// What one turn is now, by its id alone.
pub fn turn(
  database: Connection,
  turn_id: String,
) -> Result(domain.State, Refusal) {
  use id <- result.try(
    domain.read_turn(turn_id) |> result.map_error(refusal.Rejected),
  )
  postgres.turn(database, id) |> result.map_error(store_refusal)
}

pub fn store_refusal(error: StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> refusal.TryAgain
    ports.StoreDefect(detail:) -> refusal.StoreDefect(detail)
    ports.StoreRefused(domain.UnknownSession) -> refusal.UnknownSession
    ports.StoreRefused(domain.UnknownTurn) -> refusal.UnknownTurn
    ports.StoreRefused(domain.UnknownMessage)
    | ports.StoreRefused(domain.TurnIdReused)
    | ports.StoreRefused(domain.ClaimFinished)
    | ports.StoreRefused(domain.SandboxBusy)
    | ports.StoreRefused(domain.NotClaimed)
    | ports.StoreRefused(domain.ClaimLost)
    | ports.StoreRefused(domain.TurnFinished)
    | ports.StoreRefused(domain.TurnStopped)
    | ports.StoreRefused(domain.StopNotRequested)
    | ports.StoreRefused(domain.Retry) ->
      refusal.StoreDefect("unexpected refusal")
  }
}
