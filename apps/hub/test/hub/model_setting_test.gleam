import gleam/dict
import gleam/int
import gleam/list
import gleam/string
import hub/config.{Invalid, Missing, TooLow}
import hub/model_profile
import hub/model_retry
import hub/support
import models

const additional = "KUMOREN_ADDITIONAL_MODELS"

fn read(
  extra: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  let values = dict.from_list(list.append(support.settings(), extra))
  config.read(support.reader(values))
}

fn settings(id: String, model: String) -> List(#(String, String)) {
  let prefix = "KUMOREN_" <> id <> "_"
  [
    #(prefix <> "MODEL", model),
    #(prefix <> "MODEL_PROFILE", "guided"),
    #(prefix <> "PRICE_VERSION", "test-2"),
    #(prefix <> "INPUT_PRICE", "3000000"),
    #(prefix <> "OUTPUT_PRICE", "4000000"),
    #(prefix <> "MAX_OUTPUT_TOKENS", "2000"),
    #(prefix <> "CONTEXT_TOKENS", "12000"),
    #(prefix <> "MODEL_IMAGE_TOKENS", "2500"),
    #(prefix <> "MODEL_URL", "http://second.invalid/v1"),
    #(prefix <> "MODEL_KEY", "second-key"),
    #(prefix <> "MODEL_TIMEOUT_SECONDS", "120"),
    #(prefix <> "TURN_LIMIT_MICRO", "900000"),
    #(prefix <> "TURN_REQUEST_LIMIT", "8"),
  ]
}

fn fast(
  extra: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  read([#(additional, "FAST"), ..list.append(settings("FAST", "local"), extra)])
}

pub fn every_model_keeps_its_own_profile_route_and_limits_test() -> Nil {
  let both = list.append(settings("FAST", "local"), settings("V2", "vision"))
  let assert Ok(config) = read([#(additional, "V2,FAST"), ..both])
  let assert [vision, local] = config.additional_models
  assert config.model == support.model
  assert config.model_profile == model_profile.Free
  assert models.image_tokens(config.route) == 0
  assert vision.model == "vision"
  assert local.model == "local"
  assert local.model_profile == model_profile.Guided
  assert local.input_tokens == 10_000
  assert models.image_tokens(local.route) == 2500
  assert local.turn_limit_micro == 900_000
  assert local.turn_request_limit == 8
  assert Ok(local.retry) == model_retry.policy(120)
}

pub fn unset_or_empty_list_keeps_only_the_original_model_test() -> Nil {
  let assert Ok(unset) = read([])
  let assert Ok(empty) = read([#(additional, "")])
  assert unset.additional_models == []
  assert empty.additional_models == []
}

pub fn additional_models_need_distinct_uppercase_ids_test() -> Nil {
  use ids <- list.each([
    "fast", "FAST,FAST", "FAST,", ",FAST", "FAST,,OTHER", "FAST, OTHER", "A-B",
    "1A", "CACHED",
  ])
  assert read([#(additional, ids)]) == Error(Invalid(additional))
}

pub fn additional_models_never_borrow_the_first_models_settings_test() -> Nil {
  assert read([#(additional, "FAST")]) == Error(Missing("KUMOREN_FAST_MODEL"))
  use name <- list.each([
    "KUMOREN_FAST_MODEL_PROFILE", "KUMOREN_FAST_PRICE_VERSION",
    "KUMOREN_FAST_INPUT_PRICE", "KUMOREN_FAST_OUTPUT_PRICE",
    "KUMOREN_FAST_MAX_OUTPUT_TOKENS", "KUMOREN_FAST_CONTEXT_TOKENS",
    "KUMOREN_FAST_MODEL_URL", "KUMOREN_FAST_MODEL_KEY",
    "KUMOREN_FAST_MODEL_TIMEOUT_SECONDS", "KUMOREN_FAST_TURN_LIMIT_MICRO",
    "KUMOREN_FAST_TURN_REQUEST_LIMIT",
  ])
  let rest =
    list.filter(settings("FAST", "local"), fn(entry) { entry.0 != name })
  assert read([#(additional, "FAST"), ..rest]) == Error(Missing(name))
}

pub fn the_same_model_cannot_be_listed_twice_test() -> Nil {
  assert fast([#("KUMOREN_FAST_MODEL", support.model)])
    == Error(Invalid("KUMOREN_FAST_MODEL"))
  let both = list.append(settings("FAST", "local"), settings("OTHER", "local"))
  assert read([#(additional, "FAST,OTHER"), ..both])
    == Error(Invalid("KUMOREN_OTHER_MODEL"))
}

pub fn an_invalid_setting_names_the_affected_model_test() -> Nil {
  use #(name, value) <- list.each([
    #("KUMOREN_FAST_MODEL_PROFILE", "automatic"),
    #("KUMOREN_FAST_PRICE_VERSION", ""),
    #("KUMOREN_FAST_MODEL_URL", "ftp://provider/v1"),
    #("KUMOREN_FAST_MODEL_KEY", support.engine_token),
    #("KUMOREN_FAST_MODEL_TIMEOUT_SECONDS", "601"),
    #("KUMOREN_FAST_CONTEXT_TOKENS", "10191"),
    #("KUMOREN_FAST_MODEL_IMAGE_TOKENS", "2501"),
    #("KUMOREN_FAST_TURN_REQUEST_LIMIT", "0"),
  ])
  assert fast([#(name, value)]) == Error(Invalid(name))
}

pub fn cache_prices_are_checked_for_each_model_test() -> Nil {
  let mode = #("KUMOREN_FAST_PROMPT_CACHE", "cache_control")
  let cached = "KUMOREN_FAST_CACHED_INPUT_PRICE"
  let written = "KUMOREN_FAST_CACHE_WRITE_PRICE"
  assert fast([mode, #("KUMOREN_CACHED_INPUT_PRICE", "100")])
    == Error(Invalid(cached))
  assert fast([mode, #(cached, "100")]) == Error(Invalid(written))
}

pub fn no_provider_can_use_the_key_of_the_memory_service_test() -> Nil {
  let key = string.repeat("h", 32)
  assert fast([
      #("KUMOREN_HINDSIGHT_URL", "http://hindsight:8888"),
      #("KUMOREN_HINDSIGHT_KEY", key),
      #("KUMOREN_FAST_MODEL_KEY", key),
    ])
    == Error(Invalid("KUMOREN_HINDSIGHT_KEY"))
}

pub fn both_limits_must_cover_the_extra_models_minimum_request_test() -> Nil {
  let assert Ok(route) =
    models.route(
      name: "local",
      price_version: "test-2",
      input_price: 3_000_000,
      output_price: 4_000_000,
      max_output_tokens: 2000,
    )
  let needed = models.smallest_request_micro(route)
  use name <- list.each([
    "KUMOREN_BUDGET_MICRO",
    "KUMOREN_FAST_TURN_LIMIT_MICRO",
  ])
  let assert Ok(_) = fast([#(name, int.to_string(needed))])
  assert fast([#(name, int.to_string(needed - 1))])
    == Error(TooLow(name:, needed:))
}
