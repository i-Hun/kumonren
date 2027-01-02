//// What an answer that came is charged: its price is recorded once, and what
//// cannot be recorded keeps the maximum counted.

import models/complete/settlement
import models/domain
import models/ports

/// What the answer cost, as far as it is known.
pub type Billing {
  Charged(cost_micro: Int)
  /// The answer is paid. The maximum stays counted, unless the settlement was
  /// stored and only its reply was lost; then the real price is.
  Held(maximum_micro: Int, reason: HoldReason)
}

/// Why the maximum stays counted instead of the price.
pub type HoldReason {
  /// The answer came without usable token counts, so its price is not known.
  NoUsage
  /// The settlement may be stored. If it was, the real price is counted,
  /// otherwise the maximum stays counted.
  NotRecorded(detail: String)
}

/// A saved answer can outlive the tariff of its reservation.
pub type Price {
  Recorded(cost_micro: Int)
  Unknown(maximum_micro: Int)
  Current(maximum_micro: Int)
}

pub fn bill(
  meter: ports.Meter,
  timer: ports.Timer,
  route: domain.Route,
  request_id: String,
  answer: domain.Answer,
  price: Price,
) -> Billing {
  case price {
    Recorded(cost) -> Charged(cost)
    Unknown(maximum) ->
      case usable(answer) {
        True -> Held(maximum, NotRecorded("original tariff unavailable"))
        False -> Held(maximum, NoUsage)
      }
    Current(maximum) -> settle(meter, timer, route, request_id, answer, maximum)
  }
}

/// Records the price of an answer in place of the maximum of its request.
fn settle(
  meter: ports.Meter,
  timer: ports.Timer,
  route: domain.Route,
  request_id: String,
  answer: domain.Answer,
  maximum_micro: Int,
) -> Billing {
  case usable(answer) {
    False -> Held(maximum_micro:, reason: NoUsage)
    True -> {
      let domain.Answer(model:, input_tokens:, output_tokens:, cache:, ..) =
        answer
      let cost_micro =
        domain.cost_micro(route, input_tokens, output_tokens, cache)
      let usage =
        ports.Usage(
          model_actual: model,
          input_tokens:,
          output_tokens:,
          cache:,
          cost_micro:,
        )
      case settlement.settle(meter, timer, request_id, usage) {
        Ok(Nil) -> Charged(cost_micro:)
        Error(error) -> Held(maximum_micro:, reason: settle_failure(error))
      }
    }
  }
}

/// A report without an input or an output token is broken, not a price.
fn usable(answer: domain.Answer) -> Bool {
  answer.input_tokens >= 1 && answer.output_tokens >= 1
}

/// A settle that failed leaves the answer paid. The maximum stays counted, or
/// the real price if the settlement was stored and only its reply was lost.
fn settle_failure(error: ports.MeterError) -> HoldReason {
  case error {
    ports.AdmissionDenied(code) -> NotRecorded(detail: code)
    ports.BudgetExhausted -> NotRecorded(detail: "budget exhausted")
    ports.PersonLimitReached -> NotRecorded(detail: "person limit reached")
    ports.TeamLimitReached -> NotRecorded(detail: "team limit reached")
    ports.KeyLimitReached -> NotRecorded(detail: "key limit reached")
    ports.TurnLimitReached -> NotRecorded(detail: "turn limit reached")
    ports.TurnRequestsExhausted ->
      NotRecorded(detail: "turn requests exhausted")
    ports.RequestIdReused | ports.Superseded ->
      NotRecorded(detail: "request id reused")
    ports.AlreadyRequested -> NotRecorded(detail: "already requested")
    ports.AlreadySettled -> NotRecorded(detail: "already settled")
    ports.AlreadyReleased -> NotRecorded(detail: "already released")
    ports.MeterUnavailable -> NotRecorded(detail: "meter unavailable")
    ports.MeterRefused(detail:) -> NotRecorded(detail: detail)
  }
}
