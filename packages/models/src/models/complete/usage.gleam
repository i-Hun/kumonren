//// Adapter from the usage module to the meter port. The slice decides; this
//// file only converts its types.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import models/complete/series
import models/ports
import pog
import storage
import usage

/// Checks budgets only. Nothing asks whether the turn may still spend.
pub fn meter(store: usage.Store) -> ports.Meter {
  ports.Meter(
    replay: ports.InOrder,
    reserve: fn(request) { reserve(store, request, []) },
    mark_sent: fn(id, in_time) {
      case series.check_time(in_time) {
        Ok(Nil) -> mark_sent(store, id)
        Error(reason) -> {
          use _ <- result.try(
            usage.release(store, request_id: id)
            |> result.map_error(meter_error),
          )
          Error(reason)
        }
      }
    },
    settle: fn(request_id, measured) { settle(store, request_id, measured) },
    refund: fn(id, code) { refund(store, id, code, fn(_) { Nil }) },
    sent_age_ms: fn(request_id) { sent_age_ms(store, request_id) },
  )
}

/// Check authority under the same lock as each admission decision. Neither
/// the provider nor the subsequent settlement runs under that lock. `shares`
/// runs under it when money is reserved, and answers with the accounts that the
/// request counts for. The send that follows counts for the same ones.
/// `leave` reads the room for other work after locking the billed turn.
/// `admitted` joins the transaction that admits the send. `refused` hears the
/// fixed code of a reservation that money or a cap refused, after its rollback.
///
/// When the lock no longer lets the send go out (the turn was stopped or has
/// ended, or the claim was lost), nothing was sent under the id, so its
/// reservation is released at once. A new owner of a lost claim that asks under
/// the same id hears `AlreadyReleased` and passes on to the next one. The answer
/// stays the refusal of the lock; `unreturned` hears why the money stayed held,
/// until the maintenance returns it, or the operator settles a sent one.
pub fn guarded_meter(
  database: pog.Connection,
  lock: fn(pog.Connection) -> Result(Nil, ports.MeterError),
  shares: fn(pog.Connection) -> Result(List(String), ports.MeterError),
  claimed: Option(#(String, usage.Headroom)),
  admitted: fn(pog.Connection) -> Result(Nil, ports.MeterError),
  refused: fn(String) -> Nil,
  unreturned: fn(String) -> Nil,
) -> ports.Meter {
  guarded_with_cap(
    database,
    lock,
    shares,
    claimed,
    admitted,
    refused,
    unreturned,
    fn(_, _) { Ok(Allow([])) },
  )
}

/// An added cap can add shares or refuse while committing its own decision.
/// An error instead rolls back the transaction.
pub type Decision {
  Allow(shares: List(String))
  Deny(code: String)
}

pub fn guarded_with_cap(
  database: pog.Connection,
  lock: fn(pog.Connection) -> Result(Nil, ports.MeterError),
  shares: fn(pog.Connection) -> Result(List(String), ports.MeterError),
  claimed: Option(#(String, usage.Headroom)),
  admitted: fn(pog.Connection) -> Result(Nil, ports.MeterError),
  refused: fn(String) -> Nil,
  unreturned: fn(String) -> Nil,
  check: fn(pog.Connection, ports.Reserve) -> Result(Decision, ports.MeterError),
) -> ports.Meter {
  guarded_with_cap_and_headroom(
    database,
    lock,
    shares,
    claimed,
    admitted,
    refused,
    unreturned,
    check,
    0,
  )
}

/// Headroom is required in addition to the real hold; it is not reserved.
pub fn guarded_with_cap_and_headroom(
  database: pog.Connection,
  lock: fn(pog.Connection) -> Result(Nil, ports.MeterError),
  shares: fn(pog.Connection) -> Result(List(String), ports.MeterError),
  claimed: Option(#(String, usage.Headroom)),
  admitted: fn(pog.Connection) -> Result(Nil, ports.MeterError),
  refused: fn(String) -> Nil,
  unreturned: fn(String) -> Nil,
  check: fn(pog.Connection, ports.Reserve) -> Result(Decision, ports.MeterError),
  payer_headroom_micro: Int,
) -> ports.Meter {
  let store = usage.postgres(database)
  ports.Meter(
    replay: ports.InOrder,
    reserve: fn(request) {
      let outcome = {
        use transaction <- storage.transaction(database, on_failure: failed)
        use _ <- result.try(lock(transaction))
        use decision <- result.try(check(transaction, request))
        case decision {
          Deny(code) -> Ok(Some(code))
          Allow(extra) -> {
            use shares <- result.try(shares(transaction))
            reserve(
              usage.admission_with_headroom_in(
                store,
                transaction,
                claimed,
                payer_headroom_micro,
              ),
              request,
              list.append(extra, shares),
            )
            |> result.replace(None)
          }
        }
      }
      case outcome {
        Ok(None) -> Ok(Nil)
        Ok(Some(code)) -> {
          refused(code)
          Error(ports.AdmissionDenied(code))
        }
        Error(error) -> {
          case cap_code(error) {
            Some(code) -> refused(code)
            None -> Nil
          }
          Error(error)
        }
      }
    },
    mark_sent: fn(id, in_time) {
      let outcome = {
        use _ <- result.try(series.check_time(in_time))
        use transaction <- storage.transaction(database, on_failure: failed)
        use _ <- result.try(lock(transaction))
        use _ <- result.try(
          mark_sent(usage.admission_in(store, transaction, claimed), id)
          |> result.map_error(unless_spare(transaction, id, _)),
        )
        use _ <- result.try(admitted(transaction))
        series.check_time(in_time)
      }
      // A lock or time refusal rolls back the mark before release. Only
      // an unsent reservation can be returned, even with a competing sender.
      case outcome {
        Error(ports.AdmissionDenied(..)) -> give_back(store, id, unreturned)
        Ok(Nil)
        | Error(ports.BudgetExhausted)
        | Error(ports.PersonLimitReached)
        | Error(ports.TeamLimitReached)
        | Error(ports.KeyLimitReached)
        | Error(ports.TurnLimitReached)
        | Error(ports.TurnRequestsExhausted)
        | Error(ports.RequestIdReused)
        | Error(ports.Superseded)
        | Error(ports.AlreadyRequested)
        | Error(ports.AlreadyReleased)
        | Error(ports.AlreadySettled)
        | Error(ports.MeterUnavailable)
        | Error(ports.MeterRefused(..)) -> Nil
      }
      outcome
    },
    settle: fn(id, measured) { settle(store, id, measured) },
    refund: fn(id, code) { refund(store, id, code, unreturned) },
    sent_age_ms: fn(id) {
      // Only an already sent request reaches this check. Even if the spare
      // was removed, its reservation rules out abandoning the primary.
      use reserved <- result.try(
        usage.has_reservation(database, series.spare_id(id))
        |> result.replace_error(ports.MeterUnavailable),
      )
      case reserved {
        True -> Error(ports.AlreadyRequested)
        False -> sent_age_ms(store, id)
      }
    },
  )
}

/// A refused primary may have gone on to its spare, which may have answered. So
/// a repeat does not pass on to another send of the primary, even if the spare
/// was removed from the settings since.
fn unless_spare(
  transaction: pog.Connection,
  id: String,
  error: ports.MeterError,
) -> ports.MeterError {
  use <- bool.guard(error != ports.AlreadyReleased, error)
  case usage.has_reservation(transaction, series.spare_id(id)) {
    Ok(False) -> ports.AlreadyReleased
    Ok(True) -> ports.AlreadyRequested
    Error(failure) -> failed(failure)
  }
}

fn give_back(
  store: usage.Store,
  request_id: String,
  unreturned: fn(String) -> Nil,
) -> Nil {
  returned(usage.release(store, request_id:), unreturned)
}

fn refund(
  store: usage.Store,
  request_id: String,
  code: String,
  unreturned: fn(String) -> Nil,
) -> Nil {
  returned(usage.refund(store, request_id:, code:), unreturned)
}

fn returned(
  outcome: Result(usage.Outcome, usage.Refusal),
  unreturned: fn(String) -> Nil,
) -> Nil {
  case outcome {
    // Another engine with the same id sent it, or it is returned already.
    Ok(usage.Done)
    | Ok(usage.Repeated)
    | Error(usage.AlreadySent)
    | Error(usage.AlreadySettled)
    | Error(usage.AlreadyReleased) -> Nil
    Error(usage.Invalid(_) as refusal)
    | Error(usage.LimitReached(_) as refusal)
    | Error(usage.Failed(_) as refusal)
    | Error(usage.UnknownBudget as refusal)
    | Error(usage.BudgetExhausted as refusal)
    | Error(usage.TurnLimitReached as refusal)
    | Error(usage.TurnRequestsExhausted as refusal)
    | Error(usage.RequestIdReused as refusal)
    | Error(usage.UnknownRequest as refusal)
    | Error(usage.NotSent as refusal)
    | Error(usage.SettledDifferently as refusal)
    | Error(usage.TryAgain as refusal) -> unreturned(string.inspect(refusal))
  }
}

/// The fixed code of a refusal by money or a cap. None for any other error.
fn cap_code(error: ports.MeterError) -> Option(String) {
  case error {
    ports.BudgetExhausted -> Some("budget_exhausted")
    ports.PersonLimitReached -> Some("person_limit_reached")
    ports.TeamLimitReached -> Some("team_limit_reached")
    ports.KeyLimitReached -> Some("key_limit_reached")
    ports.TurnLimitReached -> Some("turn_limit_reached")
    ports.TurnRequestsExhausted -> Some("turn_request_limit_reached")
    ports.AdmissionDenied(..)
    | ports.RequestIdReused
    | ports.Superseded
    | ports.AlreadyRequested
    | ports.AlreadySettled
    | ports.AlreadyReleased
    | ports.MeterUnavailable
    | ports.MeterRefused(..) -> None
  }
}

fn failed(error: storage.Failure) -> ports.MeterError {
  case error {
    storage.Unavailable -> ports.MeterUnavailable
    storage.Constraint(name) -> ports.MeterRefused("constraint " <> name)
    storage.Defect(detail) -> ports.MeterRefused(detail)
  }
}

fn reserve(
  store: usage.Store,
  request: ports.Reserve,
  shares: List(String),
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
    shares:,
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

fn sent_age_ms(
  store: usage.Store,
  request_id: String,
) -> Result(Int, ports.MeterError) {
  usage.sent_age_ms(store, request_id: request_id)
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
    cached_input_tokens: measured.cache.read_tokens,
    cache_write_tokens: measured.cache.write_tokens,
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
    usage.LimitReached(account:) if account == usage.installation ->
      ports.BudgetExhausted
    usage.LimitReached(account: "person/" <> _) -> ports.PersonLimitReached
    usage.LimitReached(account: "team/" <> _) -> ports.TeamLimitReached
    usage.LimitReached(account: "key/" <> _) -> ports.KeyLimitReached
    usage.LimitReached(account:) ->
      ports.MeterRefused(detail: "limit of " <> account)
    usage.TurnLimitReached -> ports.TurnLimitReached
    usage.TurnRequestsExhausted -> ports.TurnRequestsExhausted
    usage.RequestIdReused -> ports.RequestIdReused
    usage.UnknownRequest -> ports.MeterRefused(detail: "unknown request")
    usage.NotSent -> ports.MeterRefused(detail: "not sent")
    usage.AlreadySent -> ports.AlreadyRequested
    usage.AlreadySettled -> ports.AlreadySettled
    usage.AlreadyReleased -> ports.AlreadyReleased
    usage.SettledDifferently ->
      ports.MeterRefused(detail: "settled differently")
    usage.TryAgain -> ports.MeterUnavailable
    usage.Failed(detail:) -> ports.MeterRefused(detail: detail)
  }
}
