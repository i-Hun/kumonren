//// Slice: accept one user message into a session, exactly once.

import gleam/result
import sessions/accept_message/postgres
import sessions/adapters.{type MessageStore}
import sessions/domain.{type Receipt}
import sessions/refusal.{type Refusal}

/// The request as it came. `handle` checks every value.
pub type Command {
  Command(
    session_id: String,
    request_key: String,
    text: String,
    /// The sandbox of the person. A session keeps the one of its first message.
    sandbox_name: String,
  )
}

/// Checks the message and stores it. The same key with the same text gives the
/// first receipt again.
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
  let stored = case store {
    adapters.MessagePool(database) -> postgres.accept(database, message)
    adapters.MessageWithin(transaction, automated:) ->
      postgres.append(transaction, message, automated:, next_only: False)
    adapters.NextMessageWithin(transaction) ->
      postgres.append(transaction, message, automated: False, next_only: True)
  }
  use stored <- result.try(result.map_error(stored, refusal.message_store))
  domain.receipt(message, stored)
  |> result.replace_error(refusal.RequestKeyReused)
}
