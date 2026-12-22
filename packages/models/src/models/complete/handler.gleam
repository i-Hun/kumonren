//// Slice: reserve a paid model request, send it once and settle it once.

import gleam/bool
import gleam/result
import models/domain
import models/ports

pub type Command {
  Command(
    request_id: String,
    turn_id: String,
    account: String,
    period: String,
    route: String,
    input: String,
    turn_limit_micro: Int,
  )
}

pub type Completion {
  Completion(model: String, output: String, billing: Billing)
}

pub type Billing {
  Charged(cost_micro: Int)
  Held(maximum_micro: Int, reason: HoldReason)
}

pub type HoldReason {
  /// The answer came without usable token counts, so its price is not known.
  NoUsage
  /// The price is known but not recorded. The maximum stays counted.
  NotRecorded(detail: String)
}

pub type Refusal {
  RouteNotAllowed
  BudgetExhausted
  TurnLimitReached
  RequestIdReused
  AlreadyRequested
  MeterUnavailable
  MeterRefused(detail: String)
  /// No complete answer came. The reservation keeps its full maximum.
  OutcomeUnknown(code: String)
}

pub fn handle(
  meter: ports.Meter,
  provider: ports.Provider,
  allowed_route: domain.Route,
  command: Command,
) -> Result(Completion, Refusal) {
  use <- bool.guard(
    when: command.route != domain.name(allowed_route),
    return: Error(RouteNotAllowed),
  )
  let maximum_micro = domain.maximum_micro(allowed_route, command.input)
  use _ <- result.try(
    meter.reserve(ports.Reserve(
      request_id: command.request_id,
      turn_id: command.turn_id,
      account: command.account,
      period: command.period,
      route: domain.name(allowed_route),
      request_digest: domain.digest(command.input),
      price_version: domain.price_version(allowed_route),
      maximum_micro: maximum_micro,
      turn_limit_micro: command.turn_limit_micro,
    ))
    |> result.map_error(meter_refusal),
  )
  use _ <- result.try(
    meter.mark_sent(command.request_id)
    |> result.map_error(meter_refusal),
  )
  case
    provider.send(ports.Request(
      request_id: command.request_id,
      route: domain.name(allowed_route),
      input: command.input,
      max_output_tokens: domain.max_output_tokens(allowed_route),
    ))
  {
    Error(ports.Interrupted(code:)) -> Error(OutcomeUnknown(code: code))
    Ok(answer) ->
      Ok(complete(
        meter,
        allowed_route,
        command.request_id,
        maximum_micro,
        answer,
      ))
  }
}

fn complete(
  meter: ports.Meter,
  allowed_route: domain.Route,
  request_id: String,
  maximum_micro: Int,
  answer: domain.Answer,
) -> Completion {
  let billing = case usable(answer) {
    False -> Held(maximum_micro: maximum_micro, reason: NoUsage)
    True -> {
      let cost_micro =
        domain.cost_micro(
          allowed_route,
          answer.input_tokens,
          answer.output_tokens,
        )
      case
        meter.settle(
          request_id,
          ports.Usage(
            model_actual: answer.model,
            input_tokens: answer.input_tokens,
            output_tokens: answer.output_tokens,
            cost_micro: cost_micro,
          ),
        )
      {
        Ok(Nil) -> Charged(cost_micro: cost_micro)
        Error(error) ->
          Held(maximum_micro: maximum_micro, reason: settle_failure(error))
      }
    }
  }
  Completion(model: answer.model, output: answer.output, billing: billing)
}

/// Input tokens above zero mean the request was paid. A negative output count
/// is nonsense, and a zero input would make a paid request free.
fn usable(answer: domain.Answer) -> Bool {
  answer.input_tokens >= 1 && answer.output_tokens >= 0
}

fn meter_refusal(error: ports.MeterError) -> Refusal {
  case error {
    ports.BudgetExhausted -> BudgetExhausted
    ports.TurnLimitReached -> TurnLimitReached
    ports.RequestIdReused -> RequestIdReused
    ports.AlreadyRequested -> AlreadyRequested
    ports.MeterUnavailable -> MeterUnavailable
    ports.MeterRefused(detail:) -> MeterRefused(detail: detail)
  }
}

/// A settle that failed leaves the answer paid but its price unrecorded, so the
/// maximum stays counted.
fn settle_failure(error: ports.MeterError) -> HoldReason {
  case error {
    ports.BudgetExhausted -> NotRecorded(detail: "budget exhausted")
    ports.TurnLimitReached -> NotRecorded(detail: "turn limit reached")
    ports.RequestIdReused -> NotRecorded(detail: "request id reused")
    ports.AlreadyRequested -> NotRecorded(detail: "already requested")
    ports.MeterUnavailable -> NotRecorded(detail: "meter unavailable")
    ports.MeterRefused(detail:) -> NotRecorded(detail: detail)
  }
}
