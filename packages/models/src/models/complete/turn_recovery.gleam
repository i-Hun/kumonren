//// Recovery only: never marks a projected reservation sent from baseline.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import models/domain
import models/ports
import models/turn_projection
import pog
import usage

pub opaque type Recovery {
  Recovery(turn: turn_projection.TurnInput, database: pog.Connection)
}

pub fn new(
  turn: turn_projection.TurnInput,
  database: pog.Connection,
) -> Option(Recovery) {
  case turn_projection.is_exact(turn) {
    True -> None
    False -> Some(Recovery(turn:, database:))
  }
}

pub fn digest(
  recovery: Option(Recovery),
  route: domain.Route,
  text: String,
) -> String {
  case recovery {
    Some(recovery) -> turn_projection.digest(recovery.turn, route)
    None -> domain.request_digest(route, text)
  }
}

pub fn baseline_digest(
  recovery: Option(Recovery),
  route: domain.Route,
  exact: String,
) -> String {
  case recovery {
    Some(recovery) ->
      domain.request_digest(route, turn_projection.baseline(recovery.turn))
    None -> exact
  }
}

pub fn matches(
  recovery: Option(Recovery),
  route: domain.Route,
  stored: String,
) -> Bool {
  case recovery {
    Some(recovery) -> turn_projection.can_recover(recovery.turn, route, stored)
    None -> False
  }
}

pub fn maximum(
  recovery: Option(Recovery),
  id: String,
  digest: String,
) -> Result(Int, ports.MeterError) {
  use recovery <- result.try(option.to_result(recovery, ports.RequestIdReused))
  use stored <- result.try(
    usage.reservation(recovery.database, id)
    |> result.replace_error(ports.MeterUnavailable),
  )
  case stored {
    Some(stored) if stored.request_digest == digest -> Ok(stored.maximum_micro)
    Some(_) | None -> Error(ports.RequestIdReused)
  }
}

/// Recheck authority using the existing hold's identity. Release is atomic
/// against mark_sent, so a competing send can never be followed by fresh work.
pub fn release(
  recovery: Option(Recovery),
  route: domain.Route,
  meter: ports.Meter,
  request: ports.Reserve,
  spare_id: String,
  go_on: fn() -> Bool,
  otherwise: ports.MeterError,
) -> Result(Nil, ports.MeterError) {
  use recovery <- result.try(option.to_result(recovery, otherwise))
  use <- bool.guard(
    !turn_projection.baseline_only(recovery.turn),
    Error(otherwise),
  )
  use found <- result.try(
    usage.reservation(recovery.database, request.request_id)
    |> result.replace_error(ports.MeterUnavailable),
  )
  use stored <- result.try(option.to_result(found, otherwise))
  use <- bool.guard(
    stored.turn_id != request.turn_id
      || stored.account != request.account
      || stored.period != request.period
      || stored.route != request.route
      || stored.price_version != request.price_version
      || !turn_projection.can_recover(
      recovery.turn,
      route,
      stored.request_digest,
    ),
    Error(otherwise),
  )
  use states <- result.try(
    usage.series_reservations(recovery.database, [request.request_id, spare_id])
    |> result.replace_error(ports.MeterUnavailable),
  )
  // A refused send is passed as on an exact replay: the meter tells it from an
  // uncertain one, and neither may be sent again under this id.
  use <- bool.lazy_guard(was_sent(states, request.request_id), fn() {
    let permitted = meter.mark_sent(request.request_id, None)
    case permitted == Error(ports.AlreadyReleased) {
      True -> Ok(Nil)
      False -> Error(ports.AlreadyRequested)
    }
  })
  use <- bool.guard(
    !may_release(states, request.request_id) || !go_on(),
    Error(ports.AlreadyRequested),
  )
  use _ <- result.try(meter.reserve(
    ports.Reserve(
      ..request,
      request_digest: stored.request_digest,
      maximum_micro: stored.maximum_micro,
    ),
  ))
  case
    usage.release(
      usage.postgres(recovery.database),
      request_id: request.request_id,
    )
  {
    Ok(_) -> Ok(Nil)
    Error(usage.AlreadySent) | Error(usage.AlreadySettled) ->
      Error(ports.AlreadyRequested)
    Error(usage.TryAgain) -> Error(ports.MeterUnavailable)
    Error(usage.Invalid(_))
    | Error(usage.UnknownBudget)
    | Error(usage.BudgetExhausted)
    | Error(usage.LimitReached(_))
    | Error(usage.TurnLimitReached)
    | Error(usage.TurnRequestsExhausted)
    | Error(usage.RequestIdReused)
    | Error(usage.UnknownRequest)
    | Error(usage.NotSent)
    | Error(usage.AlreadyReleased)
    | Error(usage.SettledDifferently)
    | Error(usage.Failed(_)) ->
      Error(ports.MeterRefused("could not release projected reservation"))
  }
}

fn was_sent(states: List(usage.Sent), id: String) -> Bool {
  case states {
    [state] -> state.request_id == id && state.state == "sent"
    _ -> False
  }
}

fn may_release(states: List(usage.Sent), id: String) -> Bool {
  case states {
    [state] ->
      state.request_id == id
      && { state.state == "reserved" || state.state == "released" }
    _ -> False
  }
}
