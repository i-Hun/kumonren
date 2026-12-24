//// Slice: accept one user message into a session, exactly once.

import gleam/result
import sessions/domain.{type Receipt}
import sessions/ports.{type MessageStore}
import sessions/refusal.{type Refusal}

pub type Command {
  Command(
    session_id: String,
    request_key: String,
    text: String,
    /// The sandbox of the person. A session keeps the one of its first message.
    sandbox_name: String,
  )
}

pub fn handle(
  store: MessageStore,
  command: Command,
) -> Result(Receipt, Refusal) {
  use message <- result.try(
    domain.message(
      session_id: command.session_id,
      request_key: command.request_key,
      text: command.text,
      sandbox_name: command.sandbox_name,
    )
    |> result.map_error(refusal.Rejected),
  )
  use stored <- result.try(
    store.append(message) |> result.map_error(store_refusal),
  )
  domain.receipt(message, stored)
  |> result.replace_error(refusal.RequestKeyReused)
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> refusal.TryAgain
    ports.StoreDefect(detail:) -> refusal.StoreDefect(detail)
    // The message store never refuses a decision; only the turn store does.
    ports.StoreRefused(_) -> refusal.StoreDefect("message store refused")
  }
}
