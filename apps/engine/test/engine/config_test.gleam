import engine/config
import gleam/dict
import gleam/list
import gleam/option.{None, Some}

fn read(
  values: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  config.read(dict.get(dict.from_list(values), _))
}

const url = #("KUMONREN_HUB_URL", "http://hub:4000")

const token = #("KUMONREN_ENGINE_TOKEN", "synthetic")

pub fn invalid_worker_limits_prevent_startup_test() -> Nil {
  let name = "KUMONREN_ENGINE_CONCURRENCY"
  use value <- list.each(["", "0", "-1", "9", "1.5", "many", " 2"])
  assert read([url, token, #(name, value)]) == Error(config.Invalid(name))
}

pub fn bounded_workers_test() -> Nil {
  let name = "KUMONREN_ENGINE_CONCURRENCY"
  let assert Ok(defaults) = read([url, token])
  let assert Ok(one) = read([url, token, #(name, "1")])
  let assert Ok(eight) = read([url, token, #(name, "8")])
  assert defaults.concurrency == 2
  assert one.concurrency == 1
  assert eight.concurrency == 8
}

pub fn both_settings_are_needed_test() -> Nil {
  let assert Ok(settings) = read([url, token])
  assert settings.hub_url == "http://hub:4000"
  assert settings.engine_token == "synthetic"
  assert !settings.finish_batches
  assert read([token]) == Error(config.Missing("KUMONREN_HUB_URL"))
  assert read([url]) == Error(config.Missing("KUMONREN_ENGINE_TOKEN"))
  assert read([#("KUMONREN_HUB_URL", "http://hub:4000/"), token])
    == Error(config.Invalid("KUMONREN_HUB_URL"))
}

pub fn only_skip_and_finish_are_steering_policies_test() -> Nil {
  let name = "KUMONREN_ENGINE_STEER_POLICY"
  let policy = fn(value) { read([url, token, #(name, value)]) }
  let assert Ok(skip) = policy("skip")
  let assert Ok(finish) = policy("finish")
  assert !skip.finish_batches
  assert finish.finish_batches
  assert policy("") == Error(config.Invalid(name))
  assert policy("Finish") == Error(config.Invalid(name))
}

pub fn the_listener_is_off_without_its_port_test() -> Nil {
  let name = "KUMONREN_METRICS_PORT"
  let assert Ok(off) = read([url, token])
  let assert Ok(on) = read([url, token, #(name, "9464")])
  assert off.metrics_port == None
  assert on.metrics_port == Some(9464)
  assert read([url, token, #(name, "no")]) == Error(config.Invalid(name))
}
