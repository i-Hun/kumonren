//// Rules of the models module. Pure: no database, clock, network or process.

import gleam/bit_array
import gleam/crypto
import gleam/int
import gleam/list
import gleam/result
import gleam/string

const per_million = 1_000_000

const id_limit = 128

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/"

/// Room for the tokens of the chat template. A token is at least one byte, so
/// the bytes of the input are an upper bound for its tokens.
const template_room = 1024

/// A price that came from the configuration of the hub.
pub opaque type Route {
  Route(
    name: String,
    price_version: String,
    input_price: Int,
    output_price: Int,
    max_output_tokens: Int,
    /// The most tokens of one image, 0 when the model sees none.
    image_tokens: Int,
  )
}

/// Why there is no route.
pub type Invalid {
  /// A configuration value no request can use. The field is named.
  InvalidField(field: String)
}

/// An adapter without a token count passes 0; the answer is then held and the
/// maximum stays counted.
pub type Answer {
  Answer(model: String, output: String, input_tokens: Int, output_tokens: Int)
}

/// How a model call ended without a complete answer. The kind decides whether
/// a second send could buy the same answer twice.
pub type Failure {
  /// No connection was made, so the request did not leave.
  NotConnected
  /// The provider answered with a status other than 200. `wait` is what its
  /// `Retry-After` header asked for.
  Refused(status: Int, wait: Wait)
  /// The answer may have been made and paid for, but was not received or not
  /// read: `timeout`, `connection`, `invalid_reply`, `reply_too_large`.
  Lost(code: String)
  /// The request did not leave and a repeat would not help: `tls`,
  /// `unknown_image`.
  Unusable(code: String)
}

/// What `Retry-After` asked for.
pub type Wait {
  NotAsked
  AskedMs(Int)
  /// The header is there but is neither a whole number of seconds nor absent.
  Unreadable
}

/// A short code of a failure, never the body or a header of the reply of the
/// provider.
pub fn failure_code(failure: Failure) -> String {
  case failure {
    NotConnected -> "connect"
    Refused(status:, ..) -> "http_" <> int.to_string(status)
    Lost(code:) -> code
    Unusable(code:) -> code
  }
}

/// Prices are microdollars per million tokens. There is no default: every value
/// comes from the configuration of the hub.
pub fn route(
  name name: String,
  price_version price_version: String,
  input_price input_price: Int,
  output_price output_price: Int,
  max_output_tokens max_output_tokens: Int,
) -> Result(Route, Invalid) {
  use _ <- result.try(check_identifier(name, "name"))
  use _ <- result.try(check_identifier(price_version, "price_version"))
  use _ <- result.try(check_positive(input_price, "input_price"))
  use _ <- result.try(check_positive(output_price, "output_price"))
  use _ <- result.try(check_positive(max_output_tokens, "max_output_tokens"))
  Ok(Route(
    name: name,
    price_version: price_version,
    input_price: input_price,
    output_price: output_price,
    max_output_tokens: max_output_tokens,
    image_tokens: 0,
  ))
}

/// The same route of a model that sees images. The bytes of an image say
/// nothing about its tokens, so their bound comes from the configuration.
pub fn seeing(route: Route, image_tokens: Int) -> Result(Route, Invalid) {
  use Nil <- result.map(check_positive(image_tokens, "image_tokens"))
  Route(..route, image_tokens:)
}

/// The most tokens of one image, 0 when the model sees none.
pub fn image_tokens(route: Route) -> Int {
  route.image_tokens
}

/// What the provider calls the model.
pub fn name(route: Route) -> String {
  route.name
}

/// Kept with every reservation, so an old charge can be explained after a
/// change of prices.
pub fn price_version(route: Route) -> String {
  route.price_version
}

/// Microdollars per million tokens.
pub fn input_price(route: Route) -> Int {
  route.input_price
}

/// Microdollars per million tokens.
pub fn output_price(route: Route) -> Int {
  route.output_price
}

/// The most that a request on this route may ask for.
pub fn max_output_tokens(route: Route) -> Int {
  route.max_output_tokens
}

/// Rounds up once at the end, so a paid request never costs zero.
pub fn cost_micro(route: Route, input_tokens: Int, output_tokens: Int) -> Int {
  let exact =
    input_tokens * route.input_price + output_tokens * route.output_price
  let round_up = per_million - 1
  { exact + round_up } / per_million
}

/// The most this request can cost. Every byte of the input is a token bound,
/// `images` of them come on top, and the rest is room for the tokens of the chat
/// template. The label that an image travels with is shorter than its name in
/// the input.
pub fn maximum_micro(route: Route, input: String, images images: Int) -> Int {
  cost_micro(
    route,
    bit_array.byte_size(bit_array.from_string(input))
      + images
      * route.image_tokens
      + template_room,
    route.max_output_tokens,
  )
}

/// The most that a request without any input can cost. No request reserves less,
/// so a lower limit refuses all of them.
pub fn smallest_request_micro(route: Route) -> Int {
  maximum_micro(route, "", images: 0)
}

/// Identifies the input in the reservation: the text itself is not stored and
/// a repeat with another input is refused.
pub fn digest(input: String) -> String {
  crypto.hash(crypto.Sha256, bit_array.from_string(input))
  |> bit_array.base16_encode
  |> string.lowercase
}

/// An identifier is 1..128 characters from `A-Za-z0-9-_.:/`.
fn check_identifier(value: String, field: String) -> Result(Nil, Invalid) {
  case is_identifier(value) {
    True -> Ok(Nil)
    False -> Error(InvalidField(field: field))
  }
}

fn is_identifier(value: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= id_limit
  && list.all(characters, string.contains(id_characters, _))
}

fn check_positive(value: Int, field: String) -> Result(Nil, Invalid) {
  case value < 1 {
    True -> Error(InvalidField(field: field))
    False -> Ok(Nil)
  }
}
