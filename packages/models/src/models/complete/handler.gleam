//// Slice: reserve a paid model request, send it once and settle it once.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import models/domain
import models/input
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
    turn_request_limit: Int,
  )
}

pub type Completion {
  Completion(
    model: String,
    output: String,
    billing: Billing,
    save_failure: Option(ports.AnswerError),
  )
}

pub type Billing {
  Charged(cost_micro: Int)
  /// The answer is paid. The maximum stays counted, unless the settlement was
  /// stored and only its reply was lost; then the real price is.
  Held(maximum_micro: Int, reason: HoldReason)
}

pub type HoldReason {
  /// The answer came without usable token counts, so its price is not known.
  NoUsage
  /// The settlement may be stored. If it was, the real price is counted,
  /// otherwise the maximum stays counted.
  NotRecorded(detail: String)
}

pub type Refusal {
  RouteNotAllowed
  /// The input is not text messages and tools. Nothing was reserved.
  InvalidInput
  BudgetExhausted
  TurnLimitReached
  TurnRequestsExhausted
  RequestIdReused
  AlreadyRequested
  AlreadyReleased
  MeterUnavailable
  MeterRefused(detail: String)
  /// The answers store could not be read. Nothing was reserved or sent.
  AnswersUnavailable
  /// No complete answer came. The reservation keeps its full maximum.
  OutcomeUnknown(code: String)
}

pub fn handle(
  meter: ports.Meter,
  answers: ports.Answers,
  provider: ports.Provider,
  allowed_route: domain.Route,
  command: Command,
) -> Result(Completion, Refusal) {
  use <- bool.guard(
    when: command.route != domain.name(allowed_route),
    return: Error(RouteNotAllowed),
  )
  use <- bool.guard(
    when: result.is_error(input.parse(command.input)),
    return: Error(InvalidInput),
  )
  let maximum_micro = domain.maximum_micro(allowed_route, command.input)
  let digest = domain.digest(command.input)
  use found <- result.try(
    answers.find(command.request_id)
    |> result.map_error(fn(_) { AnswersUnavailable }),
  )
  case found {
    Some(saved) ->
      replay(
        meter,
        allowed_route,
        command.request_id,
        maximum_micro,
        digest,
        saved,
      )
    None ->
      send(
        meter,
        answers,
        provider,
        allowed_route,
        command,
        maximum_micro,
        digest,
      )
  }
}

fn replay(
  meter: ports.Meter,
  allowed_route: domain.Route,
  request_id: String,
  maximum_micro: Int,
  digest: String,
  saved: ports.SavedAnswer,
) -> Result(Completion, Refusal) {
  use <- bool.guard(
    when: saved.input_digest != digest,
    return: Error(RequestIdReused),
  )
  let answer =
    domain.Answer(
      model: saved.model,
      output: saved.output,
      input_tokens: saved.input_tokens,
      output_tokens: saved.output_tokens,
    )
  Ok(finish(meter, allowed_route, request_id, maximum_micro, answer, None))
}

fn send(
  meter: ports.Meter,
  answers: ports.Answers,
  provider: ports.Provider,
  allowed_route: domain.Route,
  command: Command,
  maximum_micro: Int,
  digest: String,
) -> Result(Completion, Refusal) {
  use _ <- result.try(
    meter.reserve(ports.Reserve(
      request_id: command.request_id,
      turn_id: command.turn_id,
      account: command.account,
      period: command.period,
      route: domain.name(allowed_route),
      request_digest: digest,
      price_version: domain.price_version(allowed_route),
      maximum_micro: maximum_micro,
      turn_limit_micro: command.turn_limit_micro,
      turn_request_limit: command.turn_request_limit,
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
    Ok(answer) -> {
      let saved =
        ports.SavedAnswer(
          input_digest: digest,
          model: answer.model,
          output: answer.output,
          input_tokens: answer.input_tokens,
          output_tokens: answer.output_tokens,
        )
      let save_failure = case answers.save(command.request_id, saved) {
        Ok(Nil) -> None
        Error(error) -> Some(error)
      }
      Ok(finish(
        meter,
        allowed_route,
        command.request_id,
        maximum_micro,
        answer,
        save_failure,
      ))
    }
  }
}

fn finish(
  meter: ports.Meter,
  allowed_route: domain.Route,
  request_id: String,
  maximum_micro: Int,
  answer: domain.Answer,
  save_failure: Option(ports.AnswerError),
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
  Completion(
    model: answer.model,
    output: answer.output,
    billing:,
    save_failure:,
  )
}

/// A complete answer has at least one input and one output token. Zero or a
/// negative count is a broken usage report, not a price.
fn usable(answer: domain.Answer) -> Bool {
  answer.input_tokens >= 1 && answer.output_tokens >= 1
}

fn meter_refusal(error: ports.MeterError) -> Refusal {
  case error {
    ports.BudgetExhausted -> BudgetExhausted
    ports.TurnLimitReached -> TurnLimitReached
    ports.TurnRequestsExhausted -> TurnRequestsExhausted
    ports.RequestIdReused -> RequestIdReused
    ports.AlreadyRequested -> AlreadyRequested
    ports.AlreadyReleased -> AlreadyReleased
    ports.MeterUnavailable -> MeterUnavailable
    ports.MeterRefused(detail:) -> MeterRefused(detail: detail)
  }
}

/// A settle that failed leaves the answer paid. The maximum stays counted,
/// unless the settlement was stored and only its reply was lost; then the real
/// price is.
fn settle_failure(error: ports.MeterError) -> HoldReason {
  case error {
    ports.BudgetExhausted -> NotRecorded(detail: "budget exhausted")
    ports.TurnLimitReached -> NotRecorded(detail: "turn limit reached")
    ports.TurnRequestsExhausted ->
      NotRecorded(detail: "turn requests exhausted")
    ports.RequestIdReused -> NotRecorded(detail: "request id reused")
    ports.AlreadyRequested -> NotRecorded(detail: "already requested")
    ports.AlreadyReleased -> NotRecorded(detail: "already released")
    ports.MeterUnavailable -> NotRecorded(detail: "meter unavailable")
    ports.MeterRefused(detail:) -> NotRecorded(detail: detail)
  }
}
