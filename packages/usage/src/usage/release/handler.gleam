//// Slice: return the money of a reservation that was not sent, or that its
//// provider surely did not bill.

import gleam/option.{None, Some}
import gleam/result
import pog.{type Connection} as _
import usage/domain
import usage/release/postgres
import usage/store

pub type Command {
  /// The request will not be sent. A sent one is refused.
  Release(request_id: String)
  /// The request was sent and cost nothing; `code` says why. It still counts as
  /// a request of its turn.
  Refund(request_id: String, code: String)
}

/// A repeat is no error.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(domain.Step, store.StoreError) {
  let checked = {
    use _ <- result.try(domain.check_id(command.request_id))
    case command {
      Release(_) -> Ok(None)
      Refund(code:, ..) ->
        domain.check_identifier(code, "code") |> result.replace(Some(code))
    }
  }
  use refused <- result.try(checked |> result.map_error(store.Refused))
  postgres.release(database, command.request_id, refused)
}
