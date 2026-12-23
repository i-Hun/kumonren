import engine/config
import gleam/dict

fn read(values: List(#(String, String))) {
  config.read(dict.get(dict.from_list(values), _))
}

const url = #("KUMOREN_HUB_URL", "http://hub:4000")

const token = #("KUMOREN_ENGINE_TOKEN", "synthetic")

pub fn both_settings_are_needed_test() {
  let assert Ok(settings) = read([url, token])
  assert settings.hub_url == "http://hub:4000"
  assert settings.engine_token == "synthetic"
  assert !settings.finish_batches
  assert read([token]) == Error(config.Missing("KUMOREN_HUB_URL"))
  assert read([url]) == Error(config.Missing("KUMOREN_ENGINE_TOKEN"))
  assert read([#("KUMOREN_HUB_URL", "http://hub:4000/"), token])
    == Error(config.Invalid("KUMOREN_HUB_URL"))
}

pub fn only_skip_and_finish_are_steering_policies_test() {
  let name = "KUMOREN_ENGINE_STEER_POLICY"
  let policy = fn(value) { read([url, token, #(name, value)]) }
  let assert Ok(skip) = policy("skip")
  let assert Ok(finish) = policy("finish")
  assert !skip.finish_batches
  assert finish.finish_batches
  assert policy("") == Error(config.Invalid(name))
  assert policy("Finish") == Error(config.Invalid(name))
}
