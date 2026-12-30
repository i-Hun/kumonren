//// Slice: reserve money for one request before it is sent.

import gleam/option.{None, Some}
import gleam/result
import usage/domain
import usage/reserve/postgres
import usage/store

/// The most that a request may cost, and the limits that the hub sets for it.
pub type Command {
  Command(
    request_id: String,
    turn_id: String,
    account: String,
    period: String,
    route: String,
    request_digest: String,
    price_version: String,
    maximum_micro: Int,
    turn_limit_micro: Int,
    turn_request_limit: Int,
    shares: List(String),
  )
}

/// The same request again is no error, whatever became of it since.
pub fn handle(
  store: store.Store,
  command: Command,
) -> Result(domain.Step, store.StoreError) {
  use request <- result.try(
    domain.request(
      request_id: command.request_id,
      turn_id: command.turn_id,
      account: command.account,
      period: command.period,
      route: command.route,
      request_digest: command.request_digest,
      price_version: command.price_version,
      maximum_micro: command.maximum_micro,
      turn_limit_micro: command.turn_limit_micro,
      turn_request_limit: command.turn_request_limit,
      shares: command.shares,
    )
    |> result.map_error(store.Refused),
  )
  case store.admission(store) {
    Some(admission) ->
      postgres.reserve_in(
        admission.transaction,
        admission.headroom,
        request,
        payer_headroom_micro: admission.payer_headroom_micro,
      )
    None -> postgres.reserve(store.database(store), request)
  }
}
