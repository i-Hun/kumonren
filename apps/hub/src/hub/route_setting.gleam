//// What the configuration says about a model beyond
//// its name and prices: whether it sees images, and what the prompt cache of
//// its provider costs.

import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{type Problem, Invalid}
import hub/provider_setting
import model_providers
import models

/// One image may take the same share of the input as one tool result: a larger
/// one could end a turn that did nothing wrong.
const input_share = 4

/// The route with these settings. An error names the variable.
pub fn read(
  get: fn(String) -> Option(String),
  route: models.Route,
  input_tokens input_tokens: Int,
) -> Result(models.Route, Problem) {
  use route <- result.try(images(get, route, input_tokens))
  case get("KUMONREN_INPUT_PRICE") {
    // The route of a free model has no prices for its cache either.
    Some("0") -> Ok(route)
    _ -> {
      use input_price <- result.try(price(get, "KUMONREN_INPUT_PRICE", 0, True))
      cache(get, route, input_price)
    }
  }
}

/// Without a value, or with 0, the model sees no images.
fn images(
  get: fn(String) -> Option(String),
  route: models.Route,
  input_tokens: Int,
) -> Result(models.Route, Problem) {
  let name = "KUMONREN_MODEL_IMAGE_TOKENS"
  case get(name) {
    None | Some("") -> Ok(route)
    Some(text) ->
      case int.parse(text) {
        Ok(0) -> Ok(route)
        Ok(tokens) if tokens > 0 && tokens <= input_tokens / input_share ->
          models.seeing(route, tokens) |> result.replace_error(Invalid(name))
        _ -> Error(Invalid(name))
      }
  }
}

/// A cached token costs as much as any other until its price is set.
/// `KUMONREN_PROMPT_CACHE=cache_control` says that a route of chat completions
/// takes such marks; then both cache prices must be set, because the marks make
/// the provider write its cache and charge for it. A request in the format of
/// Anthropic has them unless the setting is `off`, and a provider that caches by
/// itself needs none.
fn cache(
  get: fn(String) -> Option(String),
  route: models.Route,
  input_price: Int,
) -> Result(models.Route, Problem) {
  let mode = "KUMONREN_PROMPT_CACHE"
  use format <- result.try(provider_setting.format(get))
  let own = model_providers.has_own_format(format)
  use #(hints, priced) <- result.try(case get(mode) {
    None | Some("") -> Ok(#(format == model_providers.messages, False))
    Some("cache_control") -> Ok(#(True, !own))
    Some("off") -> Ok(#(False, False))
    Some(_) -> Error(Invalid(mode))
  })
  // Both of these providers ask a quarter more for what they write into the
  // cache. Without a price of its own it is never counted for less.
  let write_default = case own {
    True -> { input_price * 5 + 3 } / 4
    False -> input_price
  }
  let cached = "KUMONREN_CACHED_INPUT_PRICE"
  let written = "KUMONREN_CACHE_WRITE_PRICE"
  use cached_price <- result.try(price(get, cached, input_price, priced))
  use write_price <- result.try(price(get, written, write_default, priced))
  models.caching(
    route,
    cached_input_price: cached_price,
    cache_write_price: write_price,
    hints:,
  )
  // Both prices are positive here, so no error of the route is left.
  |> result.replace_error(Invalid(cached))
}

fn price(
  get: fn(String) -> Option(String),
  name: String,
  otherwise: Int,
  required: Bool,
) -> Result(Int, Problem) {
  case get(name) {
    None | Some("") -> {
      use <- bool.guard(required, Error(Invalid(name)))
      Ok(otherwise)
    }
    Some(text) ->
      case int.parse(text) {
        Ok(value) if value > 0 -> Ok(value)
        _ -> Error(Invalid(name))
      }
  }
}
