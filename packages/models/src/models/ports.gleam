//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/dict.{type Dict}
import gleam/option.{type Option}
import models/domain
import models/input

/// One model request. `input` holds messages and tools; it never names a model or
/// a token limit.
pub type Request {
  Request(
    request_id: String,
    route: String,
    input: input.Checked,
    /// Every image that the input names.
    images: Dict(String, Image),
    max_output_tokens: Int,
    /// The route takes `cache_control` marks.
    cache_hints: Bool,
    /// Gets the text of the answer in parts while the model writes it, all of it
    /// before `send` returns. After an `Error` it is not called again; the
    /// answer is not affected. `None` asks for the answer as a whole.
    show: Option(fn(String) -> Result(Nil, Nil)),
  )
}

pub type Image {
  Image(media_type: String, content: BitArray)
}

pub type ImageError {
  /// The turn of the request has no such image.
  UnknownImage
  ImagesUnavailable(detail: String)
}

/// No complete answer came. The kind of failure decides whether the same
/// request may be sent again; the provider may have counted it, so the caller
/// keeps the maximum.
pub type Interrupted {
  Interrupted(failure: domain.Failure)
}

/// A clock and a pause for the waits between attempts. The handler stays pure:
/// tests pass a fake that moves the clock instead of sleeping.
pub type Timer {
  Timer(now_ms: fn() -> Int, sleep: fn(Int) -> Nil)
}

pub type Provider {
  /// The adapter must send `max_output_tokens` from the request. It must not
  /// retry by itself: a second send under a new key could pay twice.
  Provider(send: fn(Request) -> Result(domain.Answer, Interrupted))
}

pub type SavedAnswer {
  SavedAnswer(
    input_digest: String,
    model: String,
    output: String,
    input_tokens: Int,
    output_tokens: Int,
    cache: domain.Cache,
  )
}

pub type AnswerError {
  /// The store is not reachable; the outcome may be unknown.
  AnswersUnavailable
  /// A rule or a defect refused the step.
  AnswersFailed(detail: String)
}

/// For the log.
pub fn answer_error(error: AnswerError) -> String {
  case error {
    AnswersUnavailable -> "AnswerUnavailable"
    AnswersFailed(detail:) -> "AnswerFailed: " <> detail
  }
}

pub type Answers {
  Answers(
    find: fn(String) -> Result(Option(SavedAnswer), AnswerError),
    save: fn(String, SavedAnswer) -> Result(Nil, AnswerError),
  )
}

pub type Reserve {
  Reserve(
    request_id: String,
    turn_id: String,
    account: String,
    period: String,
    route: String,
    request_digest: String,
    price_version: String,
    maximum_micro: Int,
    turn_limit_micro: Int,
    turn_request_limit: Int,
  )
}

pub type Usage {
  Usage(
    model_actual: String,
    input_tokens: Int,
    output_tokens: Int,
    cache: domain.Cache,
    cost_micro: Int,
  )
}

pub type MeterError {
  AdmissionDenied(code: String)
  BudgetExhausted
  PersonLimitReached
  TeamLimitReached
  KeyLimitReached
  TurnLimitReached
  TurnRequestsExhausted
  RequestIdReused
  /// The request was sent, settled or released before.
  AlreadyRequested
  /// The reservation was released before it was sent.
  AlreadyReleased
  /// The step may or may not be stored. Repeat only with the same request key.
  MeterUnavailable
  /// A rule or a defect refused the step.
  MeterRefused(detail: String)
}

pub type Meter {
  Meter(
    reserve: fn(Reserve) -> Result(Nil, MeterError),
    mark_sent: fn(String) -> Result(Nil, MeterError),
    settle: fn(String, Usage) -> Result(Nil, MeterError),
    /// Milliseconds since the request of this id was sent.
    sent_age_ms: fn(String) -> Result(Int, MeterError),
  )
}
