//// Rules of the models module. Pure: no database, clock, network or process.

import gleam/bit_array
import gleam/crypto
import gleam/result
import gleam/string

const per_million = 1_000_000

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
  )
}

pub type Invalid {
  /// A configuration value no request can use. The field is named.
  InvalidField(field: String)
}

pub type Answer {
  Answer(model: String, output: String, input_tokens: Int, output_tokens: Int)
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
  use _ <- result.try(check_text(name, "name"))
  use _ <- result.try(check_text(price_version, "price_version"))
  use _ <- result.try(check_positive(input_price, "input_price"))
  use _ <- result.try(check_positive(output_price, "output_price"))
  use _ <- result.try(check_positive(max_output_tokens, "max_output_tokens"))
  Ok(Route(
    name: name,
    price_version: price_version,
    input_price: input_price,
    output_price: output_price,
    max_output_tokens: max_output_tokens,
  ))
}

pub fn name(route: Route) -> String {
  route.name
}

pub fn price_version(route: Route) -> String {
  route.price_version
}

pub fn input_price(route: Route) -> Int {
  route.input_price
}

pub fn output_price(route: Route) -> Int {
  route.output_price
}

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
/// and the rest is room for the tokens of the chat template.
pub fn maximum_micro(route: Route, input: String) -> Int {
  cost_micro(
    route,
    bit_array.byte_size(bit_array.from_string(input)) + template_room,
    route.max_output_tokens,
  )
}

/// Identifies the input in the reservation: the text itself is not stored and
/// a repeat with another input is refused.
pub fn digest(input: String) -> String {
  crypto.hash(crypto.Sha256, bit_array.from_string(input))
  |> bit_array.base16_encode
  |> string.lowercase
}

fn check_text(value: String, field: String) -> Result(Nil, Invalid) {
  case value == "" {
    True -> Error(InvalidField(field: field))
    False -> Ok(Nil)
  }
}

fn check_positive(value: Int, field: String) -> Result(Nil, Invalid) {
  case value < 1 {
    True -> Error(InvalidField(field: field))
    False -> Ok(Nil)
  }
}
