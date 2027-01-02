//// Recovery only: never marks a projected reservation sent from baseline.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import models/complete/billing
import models/domain
import models/ports
import models/turn_projection
import pog
import usage

/// What a projected hold found by its baseline allows.
pub type Recovered {
  /// Returned unsent: the series goes on as after any returned money.
  Released
  /// Sent, its answer not saved here: only a saved later attempt may be replayed.
  ReplayOnly
}

pub opaque type Recovery {
  Recovery(turn: turn_projection.TurnInput, database: pog.Connection)
}

pub fn new(
  turn: turn_projection.TurnInput,
  database: pog.Connection,
) -> Option(Recovery) {
  Some(Recovery(turn:, database:))
}

/// Whether the repeated input is the projected one of its first send.
pub fn projected(recovery: Option(Recovery)) -> Bool {
  case recovery {
    Some(recovery) ->
      !turn_projection.is_exact(recovery.turn)
      && !turn_projection.baseline_only(recovery.turn)
    None -> False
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

fn matches(
  recovery: Option(Recovery),
  route: domain.Route,
  stored: String,
) -> Bool {
  case recovery {
    Some(recovery) -> turn_projection.can_recover(recovery.turn, route, stored)
    None -> False
  }
}

/// A paid answer from another claim can stand in for a reworded request,
/// but not for a different route or a different input of the same owner.
fn check_answer(
  meter: ports.Meter,
  request: ports.Reserve,
  saved: ports.SavedAnswer,
) -> Result(Nil, ports.MeterError) {
  let same_model = saved.route == "" || saved.route == request.route
  let same_input = saved.input_digest == request.request_digest
  use <- bool.guard(same_model && same_input, Ok(Nil))
  let reserved = meter.reserve(request)
  use <- bool.guard(reserved == Error(ports.Superseded), case same_model {
    True -> Ok(Nil)
    False -> Error(ports.MeterRefused("answered by " <> saved.route))
  })
  use _ <- result.try(reserved)
  Error(ports.RequestIdReused)
}

/// A replay is not a new purchase. Only retry an outstanding settlement
/// when the reservation still identifies the same pricing terms.
pub fn price(
  recovery: Option(Recovery),
  meter: ports.Meter,
  request: ports.Reserve,
  route: domain.Route,
  saved: ports.SavedAnswer,
) -> Result(billing.Price, ports.MeterError) {
  let digest = saved.input_digest
  let recovered =
    matches(recovery, route, digest)
    && { saved.route == "" || saved.route == request.route }
  use _ <- result.try(case recovered {
    True -> Ok(Nil)
    False -> check_answer(meter, request, saved)
  })
  let ordinary = meter.replay == ports.InOrder
  case recovery {
    Some(recovery) if recovered || !ordinary ->
      stored_price(recovery.database, request, digest, recovered, ordinary)
    None | Some(_) -> Ok(billing.Current(request.maximum_micro))
  }
}

fn stored_price(
  database: pog.Connection,
  request: ports.Reserve,
  digest: String,
  recovered: Bool,
  ordinary: Bool,
) -> Result(billing.Price, ports.MeterError) {
  let id = request.request_id
  use found <- result.try(
    usage.reservation(database, id)
    |> result.replace_error(ports.MeterUnavailable),
  )
  use stored <- result.try(option.to_result(found, ports.RequestIdReused))
  use <- bool.guard(
    stored.request_digest != digest
      || stored.turn_id != request.turn_id
      || stored.route != request.route,
    Error(ports.RequestIdReused),
  )
  let maximum = stored.maximum_micro
  use <- bool.guard(ordinary, Ok(billing.Current(maximum)))
  use attempts <- result.try(
    usage.attempts(database, stored.turn_id, id)
    |> result.replace_error(ports.MeterUnavailable),
  )
  use attempt <- result.try(
    list.find(attempts, fn(row) { row.request_id == id })
    |> result.replace_error(ports.MeterUnavailable),
  )
  let unchanged =
    stored.price_version == request.price_version
    && {
      recovered
      || {
        digest == request.request_digest && maximum == request.maximum_micro
      }
    }
  case attempt.cost_micro {
    Some(cost) -> Ok(billing.Recorded(cost))
    None if unchanged -> Ok(billing.Current(maximum))
    None -> Ok(billing.Unknown(maximum))
  }
}

/// Recheck authority using the existing hold's identity. Release is atomic
/// against mark_sent, so a competing send can never be followed by fresh work.
pub fn recover(
  recovery: Option(Recovery),
  route: domain.Route,
  meter: ports.Meter,
  request: ports.Reserve,
  spare_id: String,
  go_on: fn() -> Bool,
  otherwise: ports.MeterError,
) -> Result(Recovered, ports.MeterError) {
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
  use <- bool.guard(was_sent(states, request.request_id), Ok(ReplayOnly))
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
    Ok(_) -> Ok(Released)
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
  list.any(states, fn(state) { state.request_id == id && state.state == "sent" })
}

fn may_release(states: List(usage.Sent), id: String) -> Bool {
  case states {
    [state] ->
      state.request_id == id
      && { state.state == "reserved" || state.state == "released" }
    _ -> False
  }
}
