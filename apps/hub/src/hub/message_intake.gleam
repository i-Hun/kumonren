//// Stores a message of a person and opens its turn, in one transaction.

import gleam/bit_array
import gleam/crypto
import gleam/result
import gleam/string
import pog
import sessions
import storage

/// Commit receipt and scheduling together. A correction already has a target.
/// `choose` runs only for a new message.
pub fn accept(
  db: pog.Connection,
  session_id: String,
  request_key: String,
  text: String,
  sandbox_name: String,
  choose: fn(pog.Connection) -> Result(Nil, sessions.Refusal),
) -> Result(sessions.Receipt, sessions.Refusal) {
  use tx <- storage.transaction(db, fn(failure) {
    case failure {
      storage.Unavailable -> sessions.TryAgain
      storage.Constraint(name) -> sessions.StoreDefect(name)
      storage.Defect(detail) -> sessions.StoreDefect(detail)
    }
  })
  let #(messages, turns) = sessions.in_transaction(tx)
  use receipt <- result.try(sessions.accept_message(
    messages,
    session_id:,
    request_key:,
    text:,
    sandbox_name:,
  ))
  use _ <- result.try(case receipt {
    sessions.Accepted(..) -> choose(tx)
    sessions.Replayed(..) -> Ok(Nil)
  })
  sessions.open_turn(
    turns,
    turn_id: new_turn_id(),
    session_id:,
    message_sequence: receipt.sequence,
  )
  |> result.replace(receipt)
}

fn new_turn_id() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}
