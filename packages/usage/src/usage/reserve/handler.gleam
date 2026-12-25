//// Slice: reserve money for one request before it is sent.

import gleam/result
import usage/domain
import usage/ports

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
  store: ports.Store,
  command: Command,
) -> Result(domain.Step, ports.StoreError) {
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
    |> result.map_error(ports.Refused),
  )
  store.reserve(request)
}
