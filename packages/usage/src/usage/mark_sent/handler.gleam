//// Slice: mark one reservation as sent. This is the permission to send, and it
//// succeeds exactly once.

import gleam/option.{None, Some}
import gleam/result
import usage/domain
import usage/mark_sent/postgres
import usage/store

/// The request that is about to be sent.
pub type Command {
  Command(request_id: String)
}

/// Only `Ok(Nil)` permits sending.
pub fn handle(
  store: store.Store,
  command: Command,
) -> Result(Nil, store.StoreError) {
  use _ <- result.try(
    domain.check_id(command.request_id)
    |> result.map_error(store.Refused),
  )
  case store.admission(store) {
    Some(admission) ->
      postgres.mark_in(
        admission.transaction,
        admission.sender,
        command.request_id,
      )
    None -> postgres.mark_sent(store.database(store), command.request_id)
  }
}
