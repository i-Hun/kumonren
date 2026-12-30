//// Bind work of the hub to an open launcher command.

import gleam/bit_array
import gleam/crypto
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pog
import sessions/sandbox_operation/handler
import sessions/sandbox_operation/sql
import storage

/// Check the exact command, without letting a finish interrupt the decision.
pub fn lock(
  transaction: pog.Connection,
  operation_id: String,
  sandbox: String,
  turn_id: String,
  claim_number: Int,
) -> Result(Option(String), storage.Failure) {
  case handler.parse(operation_id) {
    None -> Ok(None)
    Some(id) -> {
      use command <- result.map(
        sql.lock_command(transaction, id, sandbox, turn_id, claim_number)
        |> result.map_error(storage.failure),
      )
      case command.rows {
        [] -> None
        _ -> Some(id)
      }
    }
  }
}

/// Reserve a child that only the hub will finish, in the same transaction as
/// its decision to send. Recheck the lease, stop and sandbox after waiting.
pub fn hold(
  transaction: pog.Connection,
  locked_id: String,
  sandbox: String,
  turn_id: String,
  session_id: String,
  claim_number: Int,
) -> Result(Option(String), storage.Failure) {
  let hold =
    crypto.hash(crypto.Sha256, <<"keyed-get/", locked_id:utf8>>)
    |> bit_array.base16_encode
    |> string.slice(0, 32)
    |> string.lowercase
  use saved <- result.map(
    sql.admit(
      transaction,
      hold,
      "command",
      turn_id,
      session_id,
      claim_number,
      sandbox,
    )
    |> result.map_error(storage.failure),
  )
  case saved.rows {
    [] -> None
    _ -> Some(hold)
  }
}
