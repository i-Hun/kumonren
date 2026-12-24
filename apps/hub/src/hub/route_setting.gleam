//// What the configuration says about the one model of an installation beyond
//// its name and prices: whether it sees images, and what the prompt cache of
//// its provider costs.

import gleam/bool
import gleam/int
import gleam/result
import models

/// One image may take the same share of the input as one tool result: a larger
/// one could end a turn that did nothing wrong.
const input_share = 4

/// The route with these settings. An error names the variable.
pub fn read(
  get: fn(String) -> Result(String, Nil),
  route: models.Route,
  input_tokens input_tokens: Int,
) -> Result(models.Route, String) {
  use route <- result.try(images(get, route, input_tokens))
  use input_price <- result.try(price(get, "KUMOREN_INPUT_PRICE", 0, True))
  cache(get, route, input_price)
}

/// Without a value, or with 0, the model sees no images.
fn images(
  get: fn(String) -> Result(String, Nil),
  route: models.Route,
  input_tokens: Int,
) -> Result(models.Route, String) {
  let name = "KUMOREN_MODEL_IMAGE_TOKENS"
  case get(name) {
    Error(Nil) | Ok("") -> Ok(route)
    Ok(text) ->
      case int.parse(text) {
        Ok(0) -> Ok(route)
        Ok(tokens) if tokens > 0 && tokens <= input_tokens / input_share ->
          models.seeing(route, tokens) |> result.replace_error(name)
        _ -> Error(name)
      }
  }
}

/// A cached token costs as much as any other until its price is set.
/// `KUMOREN_PROMPT_CACHE=cache_control` says that the route takes such marks,
/// as those to Anthropic do; then both cache prices must be set, because the
/// marks make the provider write its cache and charge for it. A provider that
/// caches by itself needs no marks.
fn cache(
  get: fn(String) -> Result(String, Nil),
  route: models.Route,
  input_price: Int,
) -> Result(models.Route, String) {
  let mode = "KUMOREN_PROMPT_CACHE"
  use hints <- result.try(case get(mode) {
    Error(Nil) | Ok("") -> Ok(False)
    Ok("cache_control") -> Ok(True)
    Ok(_) -> Error(mode)
  })
  let cached = "KUMOREN_CACHED_INPUT_PRICE"
  let written = "KUMOREN_CACHE_WRITE_PRICE"
  use cached_price <- result.try(price(get, cached, input_price, hints))
  use write_price <- result.try(price(get, written, input_price, hints))
  models.caching(
    route,
    cached_input_price: cached_price,
    cache_write_price: write_price,
    hints:,
  )
  // Both prices are positive here, so no error of the route is left.
  |> result.replace_error(cached)
}

fn price(
  get: fn(String) -> Result(String, Nil),
  name: String,
  otherwise: Int,
  required: Bool,
) -> Result(Int, String) {
  case get(name) {
    Error(Nil) | Ok("") -> {
      use <- bool.guard(required, Error(name))
      Ok(otherwise)
    }
    Ok(text) ->
      case int.parse(text) {
        Ok(value) if value > 0 -> Ok(value)
        _ -> Error(name)
      }
  }
}
