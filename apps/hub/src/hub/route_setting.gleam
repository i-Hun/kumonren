//// What the configuration says about the one model of an installation beyond
//// its name and prices: whether it sees images, and what the prompt cache of
//// its provider costs.

import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{type Problem, Invalid, Missing}
import models

/// One image may take the same share of the input as one tool result: a larger
/// one could end a turn that did nothing wrong.
const input_share = 4

/// Room for the tools, the task and a few steps beside the answer.
const input_tokens_minimum = 8192

/// A request is JSON inside JSON, at most twice as long, and has to stay under
/// the body limit of the engine routes.
const context_tokens_maximum = 450_000

/// What a model request may hold: the context of the model without the room for
/// its answer. An error names the variable.
pub fn input_tokens(get: fn(String) -> Option(String)) -> Result(Int, Problem) {
  use context <- result.try(tokens(get, "KUMOREN_CONTEXT_TOKENS"))
  use output <- result.try(tokens(get, "KUMOREN_MAX_OUTPUT_TOKENS"))
  let input = context - output
  case input >= input_tokens_minimum && context <= context_tokens_maximum {
    True -> Ok(input)
    False -> Error(Invalid("KUMOREN_CONTEXT_TOKENS"))
  }
}

fn tokens(
  get: fn(String) -> Option(String),
  name: String,
) -> Result(Int, Problem) {
  use text <- result.try(get(name) |> option.to_result(Missing(name)))
  case int.parse(text) {
    Ok(number) if number > 0 -> Ok(number)
    Ok(_) | Error(Nil) -> Error(Invalid(name))
  }
}

/// The route with these settings. An error names the variable.
pub fn read(
  get: fn(String) -> Option(String),
  route: models.Route,
  input_tokens input_tokens: Int,
) -> Result(models.Route, Problem) {
  use route <- result.try(images(get, route, input_tokens))
  use input_price <- result.try(price(get, "KUMOREN_INPUT_PRICE", 0, True))
  cache(get, route, input_price)
}

/// Without a value, or with 0, the model sees no images.
fn images(
  get: fn(String) -> Option(String),
  route: models.Route,
  input_tokens: Int,
) -> Result(models.Route, Problem) {
  let name = "KUMOREN_MODEL_IMAGE_TOKENS"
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
/// `KUMOREN_PROMPT_CACHE=cache_control` says that the route takes such marks,
/// as those to Anthropic do; then both cache prices must be set, because the
/// marks make the provider write its cache and charge for it. A provider that
/// caches by itself needs no marks.
fn cache(
  get: fn(String) -> Option(String),
  route: models.Route,
  input_price: Int,
) -> Result(models.Route, Problem) {
  let mode = "KUMOREN_PROMPT_CACHE"
  use hints <- result.try(case get(mode) {
    None | Some("") -> Ok(False)
    Some("cache_control") -> Ok(True)
    Some(_) -> Error(Invalid(mode))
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
