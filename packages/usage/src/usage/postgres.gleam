//// PostgreSQL helpers shared by the adapters of every slice: one place for the
//// driver errors, the row count and the audit call.

import audit
import gleam/dict.{type Dict}
import gleam/option.{None}
import gleam/result
import pog
import storage
import usage/domain
import usage/ports

/// The error of the driver as one of this module.
pub fn query(
  result: Result(value, pog.QueryError),
) -> Result(value, ports.StoreError) {
  result.map_error(result, fn(error) { store_error(storage.failure(error)) })
}

/// Exactly one row, or a defect.
pub fn one(
  result: Result(pog.Returned(row), pog.QueryError),
  read: fn(row) -> value,
) -> Result(value, ports.StoreError) {
  use returned <- result.try(query(result))
  case returned.rows {
    [row] -> Ok(read(row))
    _ -> Error(ports.StoreDefect(detail: "expected exactly one row"))
  }
}

/// A constraint is a defect here, unless the slice looked at it before.
pub fn store_error(failure: storage.Failure) -> ports.StoreError {
  case failure {
    storage.Unavailable -> ports.StoreUnavailable
    storage.Constraint(name:) ->
      ports.StoreDefect(detail: "constraint " <> name)
    storage.Defect(detail:) -> ports.StoreDefect(detail:)
  }
}

/// The reservation state stored in the row. An unknown text is a defect.
pub fn state(text: String) -> Result(domain.State, ports.StoreError) {
  domain.state_from_text(text)
  |> result.map_error(fn(_) {
    ports.StoreDefect(detail: "unknown reservation state")
  })
}

/// A step of the turn, in the transaction of its change. After the end of the
/// turn it is refused.
pub fn record_audit(
  transaction: pog.Connection,
  turn_id: String,
  kind: String,
  facts: Dict(String, audit.Fact),
) -> Result(Nil, ports.StoreError) {
  audit.record(
    transaction,
    audit.Event(turn_id: turn_id, kind: kind, facts: facts),
  )
  |> result.map_error(store_error)
}

/// For the steps after the admission of a request: the turn may have ended.
pub fn record_late_audit(
  transaction: pog.Connection,
  turn_id: String,
  kind: String,
  facts: Dict(String, audit.Fact),
) -> Result(Nil, ports.StoreError) {
  audit.record_late(transaction, audit.Event(turn_id:, kind:, facts:))
  |> result.map_error(store_error)
}

/// An entry of the action log, in the transaction of the change it describes.
pub fn record_action(
  transaction: pog.Connection,
  name: String,
  target: String,
  facts: Dict(String, audit.Fact),
) -> Result(Nil, ports.StoreError) {
  audit.record_action(
    transaction,
    audit.Action(
      actor: audit.Installation,
      on_behalf_of: None,
      name:,
      target:,
      outcome: audit.Done,
      facts:,
    ),
  )
  |> result.map_error(store_error)
}
