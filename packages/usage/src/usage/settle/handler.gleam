//// Slice: settle one sent reservation with its real cost.

import gleam/result
import usage/domain
import usage/settle/postgres
import usage/store

/// What the provider reported and what it costs.
pub type Command {
  Command(
    request_id: String,
    model_actual: String,
    input_tokens: Int,
    output_tokens: Int,
    cached_input_tokens: Int,
    cache_write_tokens: Int,
    cost_micro: Int,
  )
}

/// Only a sent request can be settled. The same numbers again are no error.
pub fn handle(
  pool: store.Pool,
  command: Command,
) -> Result(domain.Step, store.StoreError) {
  use _ <- result.try(
    domain.check_id(command.request_id)
    |> result.map_error(store.Refused),
  )
  use measured <- result.try(
    domain.measured(
      model_actual: command.model_actual,
      input_tokens: command.input_tokens,
      output_tokens: command.output_tokens,
      cached_input_tokens: command.cached_input_tokens,
      cache_write_tokens: command.cache_write_tokens,
      cost_micro: command.cost_micro,
    )
    |> result.map_error(store.Refused),
  )
  case pool {
    store.MeterPool(database) ->
      postgres.settle(database, command.request_id, measured)
    store.OperatorPool(database) ->
      postgres.settle_by_operator(database, command.request_id, measured)
  }
}
