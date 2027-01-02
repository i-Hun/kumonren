//// The third public file of the models module, because `models` is full: paid
//// requests for sound, images and videos. Each is paid like a model
//// request: reserve, send once, settle.

import gleam/option
import gleam/result
import gleam/string
import models
import models/domain
import models/draw/handler as draw_handler
import models/draw/openai as draw_openai
import models/draw/videos as draw_videos
import models/flat_price
import models/outbound
import models/ports
import models/speak/handler as speak_handler
import models/speak/openai as speak_openai
import models/watch/handler as watch_handler
import models/watch/openai as watch_openai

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
  /// The server surely billed nothing, so the price went back.
  Unbilled(code: String)
  /// It may have been paid; the price stays counted.
  NoAnswer(code: String)
}

/// A server that makes images or videos, and its price for one. Built by
/// `openai_drawer`, `openai_filmer` or, for tests, `drawer` and `filmer`.
pub type Drawer =
  draw_handler.Drawer

pub type Drawing {
  Drawing(
    content: BitArray,
    /// `png`, `jpg` or `webp`; `mp4`, `mov` or `webm` of a video.
    extension: String,
    /// Set when the price is not recorded and stays held.
    unsettled: option.Option(String),
  )
}

/// Makes one image or video: reserve, send once, settle. The same `request_id`
/// is never sent twice.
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
    flat_price.Command(
      request_id:,
      turn_id:,
      account:,
      period:,
      turn_limit_micro:,
      turn_request_limit:,
    )
  case draw_handler.handle(meter, drawer, command, prompt) {
    Ok(flat_price.Paid(draw_handler.Drawn(content:, extension:), unsettled:)) ->
      Ok(Drawing(
        content:,
        extension:,
        unsettled: option.map(unsettled, string.inspect),
      ))
    Error(refusal) -> Error(flat_refusal(refusal))
  }
}

/// A server that answers questions about videos, and its price for one. Built
/// by `openai_watcher` or `watcher`.
pub type Watcher =
  watch_handler.Watcher

pub type Watched {
  Watched(
    answer: String,
    /// Set when the price is not recorded and stays held.
    unsettled: option.Option(String),
  )
}

/// Asks one question about one video: reserve, send once, settle. The same
/// `request_id` is never sent twice, and its answer is not kept.
pub fn watch(
  meter: models.Meter,
  watcher: Watcher,
  request_id request_id: String,
  turn_id turn_id: String,
  account account: String,
  period period: String,
  content content: BitArray,
  question question: String,
  turn_limit_micro turn_limit_micro: Int,
  turn_request_limit turn_request_limit: Int,
) -> Result(Watched, Refusal) {
  let command =
    flat_price.Command(
      request_id:,
      turn_id:,
      account:,
      period:,
      turn_limit_micro:,
      turn_request_limit:,
    )
  case watch_handler.handle(meter, watcher, command, content:, question:) {
    Ok(flat_price.Paid(answer:, unsettled:)) ->
      Ok(Watched(answer:, unsettled: option.map(unsettled, string.inspect)))
    Error(refusal) -> Error(flat_refusal(refusal))
  }
}

fn flat_refusal(refusal: flat_price.Refusal) -> Refusal {
  case refusal {
    flat_price.Unsendable -> InvalidRequest
    flat_price.Unpaid(error) -> unpaid(error)
    flat_price.Unbilled(code:) -> Unbilled(code)
    flat_price.NoAnswer(code:) -> NoAnswer(code)
  }
}

/// A server that reads text aloud, and its price per character. Built by
/// `openai_speaker` or `speaker`.
pub type Speaker =
  speak_handler.Speaker

/// The most characters that are read aloud at once.
pub const text_limit = speak_handler.text_limit

pub type Speech {
  Speech(
    /// An MP3 file.
    sound: BitArray,
    /// Set when the price is not recorded and stays held.
    unsettled: option.Option(String),
  )
}

/// Reads one text aloud: reserve, send once, settle. The same `request_id` is
/// never sent twice.
pub fn speak(
  meter: models.Meter,
  speaker: Speaker,
  request_id request_id: String,
  turn_id turn_id: String,
  account account: String,
  period period: String,
  text text: String,
) -> Result(Speech, Refusal) {
  let command =
    speak_handler.Command(request_id:, turn_id:, account:, period:, text:)
  case speak_handler.handle(meter, speaker, command) {
    Ok(speak_handler.Spoken(sound:, unsettled:, ..)) ->
      Ok(Speech(sound:, unsettled: option.map(unsettled, string.inspect)))
    Error(speak_handler.InvalidText) -> Error(InvalidRequest)
    Error(speak_handler.Unpaid(error)) -> Error(unpaid(error))
    Error(speak_handler.Unbilled(code:)) -> Error(Unbilled(code))
    Error(speak_handler.NoSound(code:)) -> Error(NoAnswer(code))
  }
}

/// A speaker behind an OpenAI-compatible URL: `url` goes up to the version,
/// `character_price` is in microdollars per million characters.
pub fn openai_speaker(
  url url: String,
  key key: String,
  model model: String,
  voice voice: String,
  price_version price_version: String,
  character_price character_price: Int,
  timeout_ms timeout_ms: Int,
) -> Result(Speaker, models.Invalid) {
  use send <- result.try(
    speak_openai.sender(url:, key:, model:, voice:, timeout_ms:)
    |> result.map_error(invalid),
  )
  use Nil <- result.map(priced(model, price_version, character_price))
  speak_handler.Speaker(model:, price_version:, character_price:, send:)
}

/// A speaker with a `send` of its own, for tests.
pub fn speaker(
  model model: String,
  price_version price_version: String,
  character_price character_price: Int,
  send send: fn(String) -> Result(BitArray, models.Interrupted),
) -> Result(Speaker, models.Invalid) {
  use Nil <- result.map(priced(model, price_version, character_price))
  let send = fake(send)
  speak_handler.Speaker(model:, price_version:, character_price:, send:)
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
  drawing(draw_handler.Image, model, price_version, image_price, send)
}

/// A drawer of videos behind an OpenAI-compatible URL: `url` goes up to the
/// version, `video_price` is in microdollars. `timeout_ms` is for the whole
/// video and `poll_ms` the pause between two looks at its state.
pub fn openai_filmer(
  url url: String,
  key key: String,
  model model: String,
  price_version price_version: String,
  video_price video_price: Int,
  timeout_ms timeout_ms: Int,
  poll_ms poll_ms: Int,
) -> Result(Drawer, models.Invalid) {
  use send <- result.try(
    draw_videos.sender(url:, key:, model:, timeout_ms:, poll_ms:)
    |> result.map_error(invalid),
  )
  use Nil <- result.map(priced(model, price_version, video_price))
  drawing(draw_handler.Video, model, price_version, video_price, send)
}

/// A watcher behind an OpenAI-compatible URL: `url` goes up to the version,
/// `video_price` is in microdollars.
pub fn openai_watcher(
  url url: String,
  key key: String,
  model model: String,
  price_version price_version: String,
  video_price video_price: Int,
  timeout_ms timeout_ms: Int,
) -> Result(Watcher, models.Invalid) {
  use send <- result.try(
    watch_openai.sender(url:, key:, model:, timeout_ms:)
    |> result.map_error(invalid),
  )
  use Nil <- result.map(priced(model, price_version, video_price))
  watch_handler.Watcher(model:, price_version:, price: video_price, send:)
}

/// A drawer with a `send` of its own, for tests.
pub fn drawer(
  model model: String,
  price_version price_version: String,
  image_price image_price: Int,
  send send: fn(String) -> Result(BitArray, models.Interrupted),
) -> Result(Drawer, models.Invalid) {
  use Nil <- result.map(priced(model, price_version, image_price))
  let send = fake(send)
  drawing(draw_handler.Image, model, price_version, image_price, send)
}

/// The same for videos.
pub fn filmer(
  model model: String,
  price_version price_version: String,
  video_price video_price: Int,
  send send: fn(String) -> Result(BitArray, models.Interrupted),
) -> Result(Drawer, models.Invalid) {
  use Nil <- result.map(priced(model, price_version, video_price))
  let send = fake(send)
  drawing(draw_handler.Video, model, price_version, video_price, send)
}

/// A watcher with a `send` of its own, for tests. It gets the media type, the
/// video and the question.
pub fn watcher(
  model model: String,
  price_version price_version: String,
  video_price video_price: Int,
  send send: fn(String, BitArray, String) -> Result(String, models.Interrupted),
) -> Result(Watcher, models.Invalid) {
  use Nil <- result.map(priced(model, price_version, video_price))
  let send =
    fake(fn(question: watch_handler.Question) {
      send(question.media_type, question.content, question.text)
    })
  watch_handler.Watcher(model:, price_version:, price: video_price, send:)
}

fn drawing(
  made: draw_handler.Made,
  model: String,
  price_version: String,
  price: Int,
  send: fn(String) -> Result(BitArray, ports.Interrupted),
) -> Drawer {
  draw_handler.Drawer(made:, model:, price_version:, price:, send:)
}

/// The `send` of a test with the failure of the port.
fn fake(
  send: fn(ask) -> Result(answer, models.Interrupted),
) -> fn(ask) -> Result(answer, ports.Interrupted) {
  fn(ask) {
    send(ask)
    |> result.map_error(fn(interrupted: models.Interrupted) {
      ports.Interrupted(failure: models.failure_to_domain(interrupted.failure))
    })
  }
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
    ports.RequestIdReused | ports.Superseded -> NotPaid("request_id_reused")
    ports.AlreadyReleased -> NotPaid("already_released")
  }
}
