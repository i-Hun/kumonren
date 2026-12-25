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
  db: pog.Connection,
  tell: store.Tell,
) -> fn(domain.Confirm) -> Result(domain.StopConfirmed, StoreError) {
  confirm(db, tell, _)
}

fn confirm(
  db: pog.Connection,
  tell: store.Tell,
  request: domain.Confirm,
) -> Result(domain.StopConfirmed, StoreError) {
  let #(turn_id, _) = domain.confirm_parts(request)
  storage.transaction(db, on_failure: store.store_error, run: fn(tx) {
    use content <- result.try(store.locked_turn(tx, turn_id))
    case decisions.decide_confirm(request, content) {
      decisions.ConfirmReplay -> Ok(domain.StopConfirmedBefore)
      decisions.ConfirmRefuse(refusal) -> Error(StoreRefused(refusal))
      decisions.ConfirmWrite ->
        store.end_stopped(tx, tell, turn_id, store.Engine)
        |> result.replace(domain.StopConfirmed)
    }
  })
}
