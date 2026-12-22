//// Public entry of the models module. Other packages import only this file.

import gleam/result
import models/complete/handler
import models/complete/openai
import models/complete/usage as usage_adapter
import models/domain
import models/ports
import usage

pub type Route =
  domain.Route

pub type Meter =
  ports.Meter

/// The adapter must send `max_output_tokens` from the request. It must not
/// retry by itself: a second send under a new key could pay twice.
pub type Provider =
  ports.Provider

pub type Invalid {
  /// A configuration value no request can use. The field is named.
  Invalid(field: String)
}

/// One model request. `input` is a JSON object with `messages` and `tools` in
/// the OpenAI shape, text only; it never names a model or a token limit. The
/// upper bound counts bytes, so `complete` refuses images and other parts that
/// are not text.
pub type Request {
  Request(
    request_id: String,
    route: String,
    input: String,
    max_output_tokens: Int,
  )
}

/// An adapter without a token count passes 0; the answer is then held and the
/// maximum stays counted.
pub type Answer {
  Answer(model: String, output: String, input_tokens: Int, output_tokens: Int)
}

/// No complete answer came. The provider may have counted the request, so the
/// caller keeps the maximum.
pub type Interrupted {
  Interrupted(
    /// A short code, never the body or a header of the reply of the provider.
    code: String,
  )
}

pub type Completion {
  Completion(model: String, output: String, billing: Billing)
}

pub type Billing {
  Charged(cost_micro: Int)
  /// The answer is paid. The maximum stays counted, unless the settlement was
  /// stored and only its reply was lost; then the real price is.
  Held(maximum_micro: Int, reason: HoldReason)
}

pub type HoldReason {
  NoUsage
  /// The settlement may be stored. If it was, the real price is counted,
  /// otherwise the maximum stays counted.
  NotRecorded(detail: String)
}

pub type Refusal {
  RouteNotAllowed
  InvalidInput
  BudgetExhausted
  TurnLimitReached
  TurnRequestsExhausted
  RequestIdReused
  AlreadyRequested
  MeterUnavailable
  MeterRefused(detail: String)
  /// It may have been paid; the maximum stays counted.
  OutcomeUnknown(code: String)
}

pub fn route(
  name name: String,
  price_version price_version: String,
  input_price input_price: Int,
  output_price output_price: Int,
  max_output_tokens max_output_tokens: Int,
) -> Result(Route, Invalid) {
  case
    domain.route(
      name: name,
      price_version: price_version,
      input_price: input_price,
      output_price: output_price,
      max_output_tokens: max_output_tokens,
    )
  {
    Ok(route) -> Ok(route)
    Error(domain.InvalidField(field:)) -> Error(Invalid(field: field))
  }
}

pub fn meter(store: usage.Store) -> Meter {
  usage_adapter.meter(store)
}

/// The adapter sends `max_output_tokens` and does not retry by itself: a
/// second send under a new key could pay twice.
pub fn provider(send: fn(Request) -> Result(Answer, Interrupted)) -> Provider {
  ports.Provider(send: fn(request) {
    case
      send(Request(
        request_id: request.request_id,
        route: request.route,
        input: request.input,
        max_output_tokens: request.max_output_tokens,
      ))
    {
      Ok(answer) ->
        Ok(domain.Answer(
          model: answer.model,
          output: answer.output,
          input_tokens: answer.input_tokens,
          output_tokens: answer.output_tokens,
        ))
      Error(Interrupted(code:)) -> Error(ports.Interrupted(code: code))
    }
  })
}

/// A provider behind an OpenAI-compatible URL, the only one in production
/// (ADR-0042). Its output is `{"content":"…","tool_calls":[{"id":"…",
/// "name":"…","arguments":"…"}]}`. A dot in a tool name travels as `_`.
pub fn openai_provider(
  url url: String,
  key key: String,
  timeout_ms timeout_ms: Int,
) -> Result(Provider, Invalid) {
  openai.endpoint(url:, key:, timeout_ms:)
  |> result.map(openai.provider)
  |> result.map_error(Invalid)
}

/// The provider is called at most once per request id. Every refusal except
/// `OutcomeUnknown` means this call did not send anything.
pub fn complete(
  meter: Meter,
  provider: Provider,
  allowed_route: Route,
  request_id request_id: String,
  turn_id turn_id: String,
  account account: String,
  period period: String,
  route route: String,
  input input: String,
  turn_limit_micro turn_limit_micro: Int,
  turn_request_limit turn_request_limit: Int,
) -> Result(Completion, Refusal) {
  handler.handle(
    meter,
    provider,
    allowed_route,
    handler.Command(
      request_id: request_id,
      turn_id: turn_id,
      account: account,
      period: period,
      route: route,
      input: input,
      turn_limit_micro: turn_limit_micro,
      turn_request_limit: turn_request_limit,
    ),
  )
  |> result.map(to_completion)
  |> result.map_error(to_refusal)
}

fn to_completion(completion: handler.Completion) -> Completion {
  case completion {
    handler.Completion(model:, output:, billing:) ->
      Completion(model:, output:, billing: to_billing(billing))
  }
}

fn to_billing(billing: handler.Billing) -> Billing {
  case billing {
    handler.Charged(cost_micro:) -> Charged(cost_micro:)
    handler.Held(maximum_micro:, reason:) ->
      Held(maximum_micro:, reason: to_hold_reason(reason))
  }
}

fn to_hold_reason(reason: handler.HoldReason) -> HoldReason {
  case reason {
    handler.NoUsage -> NoUsage
    handler.NotRecorded(detail:) -> NotRecorded(detail:)
  }
}

fn to_refusal(refusal: handler.Refusal) -> Refusal {
  case refusal {
    handler.RouteNotAllowed -> RouteNotAllowed
    handler.InvalidInput -> InvalidInput
    handler.BudgetExhausted -> BudgetExhausted
    handler.TurnLimitReached -> TurnLimitReached
    handler.TurnRequestsExhausted -> TurnRequestsExhausted
    handler.RequestIdReused -> RequestIdReused
    handler.AlreadyRequested -> AlreadyRequested
    handler.MeterUnavailable -> MeterUnavailable
    handler.MeterRefused(detail:) -> MeterRefused(detail:)
    handler.OutcomeUnknown(code:) -> OutcomeUnknown(code:)
  }
}
