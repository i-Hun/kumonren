//// Adapter from the usage module to the meter port. The slice decides; this
//// file only converts its types.

import gleam/result
import models/ports
import usage

pub fn meter(store: usage.Store) -> ports.Meter {
  ports.Meter(
    reserve: fn(request) { reserve(store, request) },
    mark_sent: fn(request_id) { mark_sent(store, request_id) },
    settle: fn(request_id, measured) { settle(store, request_id, measured) },
  )
}

fn reserve(
  store: usage.Store,
  request: ports.Reserve,
) -> Result(Nil, ports.MeterError) {
  usage.reserve(
    store,
    request_id: request.request_id,
    turn_id: request.turn_id,
    account: request.account,
    period: request.period,
    route: request.route,
    request_digest: request.request_digest,
    price_version: request.price_version,
    maximum_micro: request.maximum_micro,
    turn_limit_micro: request.turn_limit_micro,
    turn_request_limit: request.turn_request_limit,
  )
  |> result.map(step)
  |> result.map_error(meter_error)
}

fn mark_sent(
  store: usage.Store,
  request_id: String,
) -> Result(Nil, ports.MeterError) {
  usage.mark_sent(store, request_id: request_id)
  |> result.map_error(meter_error)
}

fn settle(
  store: usage.Store,
  request_id: String,
  measured: ports.Usage,
) -> Result(Nil, ports.MeterError) {
  usage.settle(
    store,
    request_id: request_id,
    model_actual: measured.model_actual,
    input_tokens: measured.input_tokens,
    output_tokens: measured.output_tokens,
    cost_micro: measured.cost_micro,
  )
  |> result.map(step)
  |> result.map_error(meter_error)
}

/// A written step and a repeated one are both success.
fn step(outcome: usage.Outcome) -> Nil {
  case outcome {
    usage.Done -> Nil
    usage.Repeated -> Nil
  }
}

fn meter_error(refusal: usage.Refusal) -> ports.MeterError {
  case refusal {
    usage.Invalid(field:) -> ports.MeterRefused(detail: "invalid " <> field)
    usage.UnknownBudget -> ports.MeterRefused(detail: "unknown budget")
    usage.BudgetExhausted -> ports.BudgetExhausted
    usage.TurnLimitReached -> ports.TurnLimitReached
    usage.TurnRequestsExhausted -> ports.TurnRequestsExhausted
    usage.RequestIdReused -> ports.RequestIdReused
    usage.UnknownRequest -> ports.MeterRefused(detail: "unknown request")
    usage.NotSent -> ports.MeterRefused(detail: "not sent")
    usage.AlreadySent -> ports.AlreadyRequested
    usage.AlreadySettled -> ports.AlreadyRequested
    usage.AlreadyReleased -> ports.AlreadyRequested
    usage.SettledDifferently ->
      ports.MeterRefused(detail: "settled differently")
    usage.TryAgain -> ports.MeterUnavailable
    usage.Failed(detail:) -> ports.MeterRefused(detail: detail)
  }
}
