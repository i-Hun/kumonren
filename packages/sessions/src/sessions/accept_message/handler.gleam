//// Slice: accept one user message into a session, exactly once.

import gleam/result
import sessions/domain.{type Invalid, type Receipt}
import sessions/ports.{type MessageStore}

pub type Command {
  Command(
    session_id: String,
    request_key: String,
    text: String,
    /// The sandbox of the person. A session keeps the one of its first message.
    sandbox_name: String,
  )
}

pub type Refusal {
  Rejected(Invalid)
  /// The request key was already used for another text.
  RequestKeyReused
  TryAgain
  Failed(detail: String)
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
    |> result.map_error(Rejected),
  )
  use stored <- result.try(
    store.append(message) |> result.map_error(store_refusal),
  )
  domain.receipt(message, stored)
  |> result.replace_error(RequestKeyReused)
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
    // The message store never refuses a decision; only the turn store does.
    ports.StoreRefused(_) -> Failed("message store refused")
  }
}
