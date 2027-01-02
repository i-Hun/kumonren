import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import models/complete/billing
import models/complete/handler
import models/complete/openai
import models/complete/retry
import models/complete/series
import models/complete/shown
import models/complete/timer as timer_adapter
import models/complete/turn_recovery
import models/complete/usage as usage_adapter
import models/domain
import models/find_answer/postgres as find_answer_postgres
import models/input
import models/outbound
import models/ports
import models/receipts
import models/transcribe/handler as transcribe_handler
import models/transcribe/openai as transcribe_openai
import models/turn_projection
import pog

pub type Route =
  domain.Route

pub type Meter =
  ports.Meter

pub type MeterError =
  ports.MeterError

pub type Provider =
  ports.Provider

pub type Policy =
  retry.Policy

pub const guarded_provider = outbound.guarded_provider

pub const before_send = outbound.before_send

pub type TurnInput =
  turn_projection.TurnInput

pub const exact_turn_input = turn_projection.exact

pub const turn_outbound = turn_projection.outbound

pub fn turn_input(
  baseline: String,
  diagnostics: List(#(String, String)),
) -> Result(TurnInput, Refusal) {
  turn_projection.build(baseline, diagnostics)
  |> result.replace_error(InvalidInput)
}

pub type Spare =
  series.Spare

pub const spare = series.Spare

pub const spare_id = series.spare_id

pub type Timer =
  ports.Timer

/// How long `complete` waits beyond the model client's timeout.
pub const send_grace_ms = openai.grace_ms

/// Why a call failed and whether a retry risks paying twice.
pub type Failure {
  NotConnected
  /// Explicit rejection before any answer. Only a smaller request may help.
  ContextOverflow
  Refused(status: Int, wait: Wait)
  Unproven(status: Int, wait: Wait)
  Lost(code: String)
  Unusable(code: String)
}

pub type Wait {
  NotAsked
  AskedMs(Int)
  Unreadable
}

pub type AnswerError =
  ports.AnswerError

pub type NotShown =
  ports.NotShown

pub const answer_error = ports.answer_error

pub const image = ports.Image

pub const not_shown = ports.NotShown

pub type ImageSource =
  fn(String) -> Result(ports.Image, ports.ImageError)

pub const unknown_image = ports.UnknownImage

pub const images_unavailable = ports.ImagesUnavailable

/// Saved answers and definitive context refusals, keyed by attempt.
pub type Answers =
  ports.Answers

/// The input bytes of a saved context refusal, never of an answer.
pub const overflow_bytes = series.overflow_bytes

pub type Invalid {
  Invalid(field: String)
}

/// Only messages, tool definitions and image references come from input.
pub type Request {
  Request(
    request_id: String,
    route: String,
    input: String,
    max_output_tokens: Int,
    cache_hints: Bool,
    show: Option(fn(String) -> Result(Nil, NotShown)),
  )
}

/// Pass zero tokens if usage is unknown: the maximum stays held.
pub type Answer {
  Answer(
    model: String,
    output: String,
    input_tokens: Int,
    output_tokens: Int,
    cached_input_tokens: Int,
    cache_write_tokens: Int,
  )
}

/// The failure determines whether a retry risks paying twice.
pub type Interrupted {
  Interrupted(failure: Failure)
}

/// If settlement succeeded but save failed, a repeat refuses instead of sending.
pub type Completion {
  Completion(
    route: String,
    model: String,
    output: String,
    billing: Billing,
    save_failure: Option(AnswerError),
    /// Interrupted attempts in order; `no_answer` means abandoned.
    retries: List(String),
  )
}

pub type Billing {
  Charged(cost_micro: Int)
  /// The maximum may stay counted if settlement could not be confirmed.
  Held(maximum_micro: Int, reason: HoldReason)
}

pub type HoldReason {
  NoUsage
  /// Settlement may have succeeded without returning confirmation.
  NotRecorded(detail: String)
}

/// Only `ContextRefused` and `OutcomeUnknown` can follow a final send.
pub type Refusal {
  /// A definitive context refusal was saved. The maximum stays counted.
  ContextRefused
  AdmissionDenied(code: String)
  RouteNotAllowed
  InvalidInput
  ImagesNotAllowed
  UnknownImage
  ImagesUnavailable(detail: String)
  BudgetExhausted
  PersonLimitReached
  TeamLimitReached
  KeyLimitReached
  TurnLimitReached
  TurnRequestsExhausted
  RequestIdReused
  AlreadyRequested
  AlreadyReleased
  MeterUnavailable
  MeterRefused(detail: String)
  /// The answers store could not be read. This call sent nothing.
  AnswersUnavailable(detail: String)
  /// The maximum stays counted unless nothing could have been billed.
  OutcomeUnknown(code: String, retries: List(String))
}

/// Prices are microdollars per million tokens; `seeing` allows images.
pub fn route(
  name name: String,
  price_version price_version: String,
  input_price input_price: Int,
  output_price output_price: Int,
  max_output_tokens max_output_tokens: Int,
) -> Result(Route, Invalid) {
  domain.route(
    name:,
    price_version:,
    input_price:,
    output_price:,
    max_output_tokens:,
  )
  |> result.map_error(fn(invalid) { Invalid(invalid.field) })
}

pub fn seeing(route: Route, image_tokens: Int) -> Result(Route, Invalid) {
  domain.seeing(route, image_tokens)
  |> result.map_error(fn(invalid) { Invalid(invalid.field) })
}

/// Set cache prices and optional retention hints. Defaults to ordinary input prices.
pub fn caching(
  route: Route,
  cached_input_price cached_input_price: Int,
  cache_write_price cache_write_price: Int,
  hints hints: Bool,
) -> Result(Route, Invalid) {
  domain.caching(route, cached_input_price:, cache_write_price:, hints:)
  |> result.map_error(fn(invalid) { Invalid(invalid.field) })
}

/// At no cost, for a model on a computer or network of one's own.
pub const free = domain.free

pub const smallest_request_micro = domain.smallest_request_micro

pub const cacheable = domain.cacheable

pub const scoped = domain.scoped

pub const request_digest = domain.request_digest

pub const max_output_tokens = domain.max_output_tokens

pub const maximum_micro = domain.maximum_micro

pub const maximum_input = domain.maximum_input

pub const maximum_for_bytes = domain.maximum_for_bytes

pub const image_tokens = domain.image_tokens

pub const name = domain.name

pub const meter = usage_adapter.meter

/// Check turn admission under the reservation lock.
pub const guarded_meter = usage_adapter.guarded_meter

pub const admission_denied = ports.AdmissionDenied

pub const meter_unavailable = ports.MeterUnavailable

pub const meter_refused = ports.MeterRefused

/// Whether the answer of this request id is saved. The text is not read.
pub const has_answer = find_answer_postgres.has_answer

pub const newest_receipt = find_answer_postgres.newest_receipt

/// Input tokens and bytes of the newest answer, including compacted attempts.
pub const last_input = receipts.last_input

/// The saved answers, in the database of the hub.
pub const postgres = receipts.postgres

/// Send once, with the requested output limit.
pub fn provider(send: fn(Request) -> Result(Answer, Interrupted)) -> Provider {
  ports.Provider(send: fn(request) {
    case
      send(Request(
        request_id: request.request_id,
        route: request.route,
        input: input.text(request.input),
        max_output_tokens: request.max_output_tokens,
        cache_hints: request.cache_hints,
        show: request.show,
      ))
    {
      Ok(answer) ->
        Ok(domain.Answer(
          model: answer.model,
          output: answer.output,
          input_tokens: answer.input_tokens,
          output_tokens: answer.output_tokens,
          cache: domain.cache(
            answer.input_tokens,
            read_tokens: answer.cached_input_tokens,
            write_tokens: answer.cache_write_tokens,
          ),
        ))
      Error(Interrupted(failure:)) ->
        Error(ports.Interrupted(failure: failure_to_domain(failure)))
    }
  })
}

pub fn failure_to_domain(failure: Failure) -> domain.Failure {
  case failure {
    NotConnected -> domain.NotConnected
    ContextOverflow -> domain.ContextOverflow
    Refused(status:, wait:) ->
      domain.Refused(status:, wait: wait_to_domain(wait))
    Unproven(status:, wait:) ->
      domain.Unproven(status:, wait: wait_to_domain(wait))
    Lost(code:) -> domain.Lost(code:)
    Unusable(code:) -> domain.Unusable(code:)
  }
}

fn wait_to_domain(wait: Wait) -> domain.Wait {
  case wait {
    NotAsked -> domain.NotAsked
    AskedMs(ms) -> domain.AskedMs(ms)
    Unreadable -> domain.Unreadable
  }
}

pub type Transcriber =
  transcribe_handler.Transcriber

/// The longest recording that is taken: five minutes.
pub const recording_byte_limit = transcribe_handler.byte_limit

/// The text of a recording and what it cost.
pub type Transcript {
  Transcript(text: String, billing: Billing)
}

pub type NotTranscribed {
  /// Neither a WAV file of 16 000 samples a second, mono, 16 bits, nor Opus.
  NotARecording
  RecordingTooLong
  /// Nothing was sent.
  NotPaid(Refusal)
  /// The price stays counted, unless the code proves that nothing was billed.
  NoTranscript(code: String)
}

/// Charge once per new recording id. Neither audio nor text is saved for replay.
pub fn transcribe(
  meter: Meter,
  transcriber: Transcriber,
  request_id request_id: String,
  turn_id turn_id: String,
  account account: String,
  period period: String,
  recording recording: BitArray,
) -> Result(Transcript, NotTranscribed) {
  let command =
    transcribe_handler.Command(
      request_id:,
      turn_id:,
      account:,
      period:,
      recording:,
    )
  case transcribe_handler.handle(meter, transcriber, command) {
    Ok(transcribe_handler.Heard(text:, cost_micro:, unsettled:)) -> {
      let billing = case unsettled {
        None -> Charged(cost_micro:)
        Some(error) ->
          Held(
            maximum_micro: cost_micro,
            reason: NotRecorded(detail: string.inspect(error)),
          )
      }
      Ok(Transcript(text:, billing:))
    }
    Error(transcribe_handler.NotARecording) -> Error(NotARecording)
    Error(transcribe_handler.TooLong) -> Error(RecordingTooLong)
    Error(transcribe_handler.Unpaid(error)) ->
      Error(NotPaid(handler_refusal_to_public(handler.meter_refusal(error))))
    Error(transcribe_handler.NoText(code:)) -> Error(NoTranscript(code:))
  }
}

/// `url` goes up to the version, `minute_price` is in microdollars.
pub fn openai_transcriber(
  url url: String,
  key key: String,
  model model: String,
  price_version price_version: String,
  minute_price minute_price: Int,
  timeout_ms timeout_ms: Int,
) -> Result(Transcriber, Invalid) {
  use send <- result.try(
    transcribe_openai.sender(url:, key:, model:, timeout_ms:)
    |> result.map_error(fn(invalid) { Invalid(outbound.field(invalid)) }),
  )
  transcribe_handler.priced(model, price_version, minute_price, send)
  |> result.map_error(fn(invalid) { Invalid(invalid.field) })
}

/// A transcriber with a `send` of its own, for tests.
pub fn transcriber(
  model model: String,
  price_version price_version: String,
  minute_price minute_price: Int,
  send send: fn(BitArray) -> Result(String, Interrupted),
) -> Result(Transcriber, Invalid) {
  transcribe_handler.priced(model, price_version, minute_price, fn(recording) {
    send(recording)
    |> result.map_error(fn(interrupted) {
      ports.Interrupted(failure: failure_to_domain(interrupted.failure))
    })
  })
  |> result.map_error(fn(invalid) { Invalid(invalid.field) })
}

/// Up to three attempts with doubling pauses, all inside one send window.
pub fn retry_policy(
  max_attempts max_attempts: Int,
  first_pause_ms first_pause_ms: Int,
  send_ms send_ms: Int,
  window_ms window_ms: Int,
) -> Result(Policy, Invalid) {
  retry.policy(max_attempts:, first_pause_ms:, send_ms:, window_ms:)
  |> result.map_error(fn(invalid) { Invalid(invalid.field) })
}

/// The real clock and the real sleep. Tests pass a fake timer to `complete`.
pub const timer = timer_adapter.timer

pub const map_output = ports.map_output

/// A provider behind an OpenAI-compatible URL. Its output is `{"content":"…","reasoning":"…",
/// "tool_calls":[{"id":"…","name":"…","arguments":"…"}],"cut":false}`. `cut` is true when the
/// output limit ended the reply; an answer saved before has no such field. A dot in a tool
/// name travels as `_`. `effort` is sent as `reasoning_effort`, `""` not at all; `plan` names
/// models supplied through a ChatGPT plan.
pub fn openai_provider(
  url url: String,
  key key: String,
  timeout_ms timeout_ms: Int,
  effort effort: String,
  plan plan: List(String),
) -> Result(Provider, Invalid) {
  openai.endpoint(url:, key:, timeout_ms:, effort:, plan:)
  |> result.map(openai.provider)
  |> result.map_error(fn(invalid) { Invalid(outbound.field(invalid)) })
}

/// Retry under a fresh id only while policy and `go_on` allow it. Saved answers
/// replay without streaming; input images are loaded before reserving.
pub fn complete(
  meter: Meter,
  answers: Answers,
  provider: Provider,
  policy: Policy,
  timer: Timer,
  allowed_route: Route,
  spare spare: Option(Spare),
  request_id request_id: String,
  turn_id turn_id: String,
  account account: String,
  period period: String,
  route route: String,
  input input: String,
  image image: ImageSource,
  turn_limit_micro turn_limit_micro: Int,
  turn_request_limit turn_request_limit: Int,
  show show: Option(fn(String, String) -> Result(Nil, NotShown)),
  go_on go_on: fn() -> Bool,
) -> Result(Completion, Refusal) {
  handler.handle(
    meter,
    answers,
    shown.guard(provider, spare, show),
    policy,
    timer,
    allowed_route,
    series.Command(
      spare:,
      request_id:,
      turn_id:,
      account:,
      period:,
      route:,
      input:,
      recovery: None,
      image:,
      turn_limit_micro: turn_limit_micro,
      turn_request_limit: turn_request_limit,
      show:,
    ),
    go_on:,
  )
  |> result.map(handler_completion_to_public)
  |> result.map_error(handler_refusal_to_public)
}

pub fn complete_turn(
  meter: Meter,
  answers: Answers,
  provider: Provider,
  policy: Policy,
  timer: Timer,
  allowed_route: Route,
  database database: pog.Connection,
  spare spare: Option(Spare),
  request_id request_id: String,
  turn_id turn_id: String,
  account account: String,
  period period: String,
  route route: String,
  input input: TurnInput,
  image image: ImageSource,
  turn_limit_micro turn_limit_micro: Int,
  turn_request_limit turn_request_limit: Int,
  show show: Option(fn(String, String) -> Result(Nil, NotShown)),
  go_on go_on: fn() -> Bool,
) -> Result(Completion, Refusal) {
  handler.handle(
    meter,
    answers,
    shown.guard(provider, spare, show),
    policy,
    timer,
    allowed_route,
    series.Command(
      spare:,
      request_id:,
      turn_id:,
      account:,
      period:,
      route:,
      input: turn_outbound(input),
      recovery: turn_recovery.new(input, database),
      image:,
      turn_limit_micro:,
      turn_request_limit:,
      show:,
    ),
    go_on:,
  )
  |> result.map(handler_completion_to_public)
  |> result.map_error(handler_refusal_to_public)
}

fn handler_completion_to_public(completion: handler.Completion) -> Completion {
  Completion(
    route: completion.route,
    model: completion.model,
    output: completion.output,
    billing: billing_to_public(completion.billing),
    save_failure: completion.save_failure,
    retries: completion.retries,
  )
}

fn billing_to_public(billing: billing.Billing) -> Billing {
  case billing {
    billing.Charged(cost_micro:) -> Charged(cost_micro:)
    billing.Held(maximum_micro:, reason:) ->
      Held(maximum_micro:, reason: hold_reason_to_public(reason))
  }
}

fn hold_reason_to_public(reason: billing.HoldReason) -> HoldReason {
  case reason {
    billing.NoUsage -> NoUsage
    billing.NotRecorded(detail:) -> NotRecorded(detail:)
  }
}

fn handler_refusal_to_public(refusal: handler.Refusal) -> Refusal {
  case refusal {
    handler.ContextRefused -> ContextRefused
    handler.AdmissionDenied(code) -> AdmissionDenied(code)
    handler.RouteNotAllowed -> RouteNotAllowed
    handler.InvalidInput -> InvalidInput
    handler.ImagesNotAllowed -> ImagesNotAllowed
    handler.UnknownImage -> UnknownImage
    handler.ImagesUnavailable(detail:) -> ImagesUnavailable(detail:)
    handler.BudgetExhausted -> BudgetExhausted
    handler.PersonLimitReached -> PersonLimitReached
    handler.TeamLimitReached -> TeamLimitReached
    handler.KeyLimitReached -> KeyLimitReached
    handler.TurnLimitReached -> TurnLimitReached
    handler.TurnRequestsExhausted -> TurnRequestsExhausted
    handler.RequestIdReused -> RequestIdReused
    handler.AlreadyRequested -> AlreadyRequested
    handler.AlreadyReleased -> AlreadyReleased
    handler.MeterUnavailable -> MeterUnavailable
    handler.MeterRefused(detail:) -> MeterRefused(detail:)
    handler.AnswersUnavailable(detail:) -> AnswersUnavailable(detail:)
    handler.OutcomeUnknown(code:, retries:) -> OutcomeUnknown(code:, retries:)
  }
}
