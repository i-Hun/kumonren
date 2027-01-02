//// Which format a model is asked in, and what its prompt cache then costs.

import gleam/dict
import gleam/list
import gleam/option
import gleam/result
import hub/company.{Invalid}
import hub/provider_setting
import hub/route_setting
import model_providers
import models

const mode = "KUMONREN_PROMPT_CACHE"

const cached = "KUMONREN_CACHED_INPUT_PRICE"

const written = "KUMONREN_CACHE_WRITE_PRICE"

const format = "KUMONREN_MODEL_FORMAT"

const anthropic = "https://api.anthropic.com/v1"

const openai = "https://api.openai.com/v1"

const elsewhere = "http://127.0.0.1:4000/v1"

fn getter(
  url: String,
  more: List(#(String, String)),
) -> fn(String) -> option.Option(String) {
  let settings =
    dict.from_list([
      #("KUMONREN_MODEL_URL", url),
      #("KUMONREN_MODEL_KEY", "key"),
      #("KUMONREN_INPUT_PRICE", "1000001"),
      ..more
    ])
  fn(name) { dict.get(settings, name) |> option.from_result }
}

fn route() -> models.Route {
  let assert Ok(route) =
    models.route(
      name: "m",
      price_version: "v1",
      input_price: 1_000_001,
      output_price: 2_000_000,
      max_output_tokens: 1000,
    )
  route
}

fn caching(
  url: String,
  more: List(#(String, String)),
) -> Result(models.Route, company.Problem) {
  route_setting.read(getter(url, more), route(), input_tokens: 100_000)
}

fn priced(
  read: Int,
  write: Int,
  hints: Bool,
) -> Result(models.Route, company.Problem) {
  models.caching(
    route(),
    cached_input_price: read,
    cache_write_price: write,
    hints:,
  )
  |> result.replace_error(Invalid("test"))
}

pub fn anthropic_gets_marks_unless_they_are_off_test() -> Nil {
  // A quarter more for what is written, rounded up.
  let default = priced(1_000_001, 1_250_002, True)
  assert caching(anthropic, []) == default
  assert caching(anthropic, [#(mode, "")]) == default
  assert caching(anthropic, [#(mode, "cache_control")]) == default
  assert caching(elsewhere, [#(format, "anthropic")]) == default
  assert caching(anthropic, [#(mode, "off")])
    == priced(1_000_001, 1_250_002, False)
  assert caching(anthropic, [#(cached, "100000"), #(written, "2000000")])
    == priced(100_000, 2_000_000, True)
  assert caching(anthropic, [#(mode, "on")]) == Error(Invalid(mode))
}

pub fn openai_caches_without_marks_test() -> Nil {
  assert caching(openai, []) == priced(1_000_001, 1_250_002, False)
  assert caching(openai, [#(cached, "100000")])
    == priced(100_000, 1_250_002, False)
}

/// Nothing changes for a server that is asked in chat completions.
pub fn chat_completions_have_marks_only_with_both_prices_test() -> Nil {
  use chat <- list.each([
    #(elsewhere, []),
    #(anthropic, [#(format, "chat")]),
    #(openai, [#(format, "chat")]),
  ])
  let caching = fn(more) { caching(chat.0, list.append(chat.1, more)) }
  assert caching([]) == priced(1_000_001, 1_000_001, False)
  assert caching([#(mode, "off")]) == priced(1_000_001, 1_000_001, False)
  assert caching([#(mode, "cache_control")]) == Error(Invalid(cached))
  assert caching([#(mode, "cache_control"), #(cached, "1")])
    == Error(Invalid(written))
}

pub fn a_wrong_format_is_named_test() -> Nil {
  let read = fn(url, more) {
    provider_setting.read(getter(url, more), [], 5)
    |> result.replace(Nil)
  }
  assert read(elsewhere, []) == Ok(Nil)
  assert read(anthropic, []) == Ok(Nil)
  assert read(elsewhere, [#(format, "openai")]) == Error(Invalid(format))
  // A plan of a person is served in chat completions alone.
  let plan = #("KUMONREN_PLAN_MODELS", "chatgpt")
  let refused = Error(Invalid("KUMONREN_PLAN_MODELS"))
  assert read(elsewhere, [plan]) == Ok(Nil)
  let model = #("KUMONREN_MODEL", "chatgpt")
  assert read(elsewhere, [plan, model, #(format, "responses")]) == refused
  assert read(openai, [plan, model]) == refused
  // The plan may be that of another model here.
  assert read(openai, [plan, #("KUMONREN_MODEL", "gpt-x")]) == Ok(Nil)
  // Each API has its own words for the effort.
  let effort = #("KUMONREN_REASONING_EFFORT", "ultra")
  assert read(anthropic, [effort])
    == Error(Invalid("KUMONREN_REASONING_EFFORT"))
}

pub fn the_setting_wins_over_the_address_test() -> Nil {
  let format = fn(url, more) { provider_setting.format(getter(url, more)) }
  assert format(anthropic, []) == Ok(model_providers.messages)
  assert format(elsewhere, [#("KUMONREN_MODEL_FORMAT", "anthropic")])
    == Ok(model_providers.messages)
  let assert Ok(chat) = format(anthropic, [#("KUMONREN_MODEL_FORMAT", "chat")])
  assert !model_providers.has_own_format(chat)
}
