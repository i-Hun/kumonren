//// PostgreSQL adapter of the confirm slice. Its queries are shared ones.

import gleam/result
import pog
import sessions/decisions
import sessions/domain
import sessions/ports.{type StoreError, StoreRefused}
import sessions/store
import storage

/// Ends the turn as stopped by its engine, in one transaction.
pub fn adapter(
  database: pog.Connection,
  tell: store.Tell,
) -> fn(domain.Confirm) -> Result(domain.StopConfirmed, StoreError) {
  confirm(database, tell, _)
}

fn confirm(
  database: pog.Connection,
  tell: store.Tell,
  request: domain.Confirm,
) -> Result(domain.StopConfirmed, StoreError) {
  let #(turn_id, _) = domain.confirm_parts(request)
  storage.transaction(
    database,
    on_failure: store.store_error,
    run: fn(transaction) {
      use content <- result.try(store.locked_turn(transaction, turn_id))
      case decisions.decide_confirm(request, content) {
        decisions.ConfirmReplay -> Ok(domain.StopConfirmedBefore)
        decisions.ConfirmRefuse(refusal) -> Error(StoreRefused(refusal))
        decisions.ConfirmWrite ->
          store.end_stopped(transaction, tell, turn_id, store.Engine)
          |> result.replace(domain.StopConfirmed)
      }
    },
  )
}
