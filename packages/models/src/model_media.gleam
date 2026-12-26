//// The third public file of the models module, because `models` is full: paid
//// requests whose answer is not text (ADR-0108). Each is paid like a model
//// request: reserve, send once, settle.

import gleam/option
import gleam/result
import gleam/string
import models
import models/domain
import models/draw/handler as draw_handler
import models/draw/openai as draw_openai
import models/outbound
import models/ports

/// Why nothing came back.
pub type Refusal {
  /// The request cannot be sent: empty or too long. Nothing was paid.
  InvalidRequest
  /// Nothing was sent: no money or no requests left.
  LimitReached
  /// This request was sent before and is not sent again.
  AlreadyRequested
  /// Nothing was sent, and it may work later.
  TryAgain
  /// Nothing was sent: the turn may not spend, or a defect.
  NotPaid(detail: String)
  /// It may have been paid; the price stays counted.
  NoAnswer(code: String)
}

/// A server that makes images, and its price per image. Built by
/// `openai_drawer` or `drawer`.
pub type Drawer =
  draw_handler.Drawer

pub type Drawing {
  Drawing(
    content: BitArray,
    /// `png`, `jpg` or `webp`.
    extension: String,
    /// Set when the price is not recorded and stays held.
    unsettled: option.Option(String),
  )
}

/// Makes one image: reserve, send once, settle. The same `request_id` is never
/// sent twice.
pub fn draw(
  meter: models.Meter,
  drawer: Drawer,
  request_id request_id: String,
  turn_id turn_id: String,
  account account: String,
  period period: String,
  prompt prompt: String,
  turn_limit_micro turn_limit_micro: Int,
  turn_request_limit turn_request_limit: Int,
) -> Result(Drawing, Refusal) {
  let command =
    draw_handler.Command(
      request_id:,
      turn_id:,
      account:,
      period:,
      prompt:,
      turn_limit_micro:,
      turn_request_limit:,
    )
  case draw_handler.handle(meter, drawer, command) {
    Ok(draw_handler.Drawn(content:, extension:, unsettled:, ..)) ->
      Ok(Drawing(
        content:,
        extension:,
        unsettled: option.map(unsettled, string.inspect),
      ))
    Error(draw_handler.InvalidPrompt) -> Error(InvalidRequest)
    Error(draw_handler.Unpaid(error)) -> Error(unpaid(error))
    Error(draw_handler.NoImage(code:)) -> Error(NoAnswer(code))
  }
}

/// A drawer behind an OpenAI-compatible URL: `url` goes up to the version,
/// `image_price` is in microdollars.
pub fn openai_drawer(
  url url: String,
  key key: String,
  model model: String,
  price_version price_version: String,
  image_price image_price: Int,
  timeout_ms timeout_ms: Int,
) -> Result(Drawer, models.Invalid) {
  use send <- result.try(
    draw_openai.sender(url:, key:, model:, timeout_ms:)
    |> result.map_error(invalid),
  )
  use Nil <- result.map(priced(model, price_version, image_price))
  draw_handler.Drawer(model:, price_version:, image_price:, send:)
}

/// A drawer with a `send` of its own, for tests.
pub fn drawer(
  model model: String,
  price_version price_version: String,
  image_price image_price: Int,
  send send: fn(String) -> Result(BitArray, models.Interrupted),
) -> Result(Drawer, models.Invalid) {
  use Nil <- result.map(priced(model, price_version, image_price))
  let send = fn(prompt) {
    send(prompt)
    |> result.map_error(fn(interrupted: models.Interrupted) {
      ports.Interrupted(failure: models.failure_to_domain(interrupted.failure))
    })
  }
  draw_handler.Drawer(model:, price_version:, image_price:, send:)
}

/// The model, the version and the price are held to the rules of a route.
fn priced(
  model: String,
  price_version: String,
  price: Int,
) -> Result(Nil, models.Invalid) {
  domain.route(
    name: model,
    price_version:,
    input_price: price,
    output_price: price,
    max_output_tokens: 1,
  )
  |> result.replace(Nil)
  |> result.map_error(fn(invalid) { models.Invalid(invalid.field) })
}

fn invalid(problem: outbound.Invalid) -> models.Invalid {
  models.Invalid(outbound.field(problem))
}

fn unpaid(error: ports.MeterError) -> Refusal {
  case error {
    ports.BudgetExhausted
    | ports.PersonLimitReached
    | ports.TeamLimitReached
    | ports.KeyLimitReached
    | ports.TurnLimitReached
    | ports.TurnRequestsExhausted -> LimitReached
    ports.AlreadyRequested | ports.AlreadySettled -> AlreadyRequested
    ports.MeterUnavailable -> TryAgain
    ports.AdmissionDenied(code:) -> NotPaid(code)
    ports.MeterRefused(detail:) -> NotPaid(detail)
    ports.RequestIdReused -> NotPaid("request_id_reused")
    ports.AlreadyReleased -> NotPaid("already_released")
  }
}
