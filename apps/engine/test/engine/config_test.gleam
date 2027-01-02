import agent_loop
import engine/config
import envoy
import gleam/dict
import gleam/list
import gleam/option.{None, Some}

fn read(
  values: List(#(String, String)),
) -> Result(config.Config, config.ConfigError) {
  let values = dict.from_list(values)
  config.read(fn(name) { dict.get(values, name) |> option.from_result })
}

const url = #("KUMONREN_HUB_URL", "http://hub:4000")

const token = #("KUMONREN_ENGINE_TOKEN", "synthetic")

pub fn invalid_worker_limits_prevent_startup_test() -> Nil {
  let name = "KUMONREN_ENGINE_CONCURRENCY"
  use value <- list.each(["", "0", "-1", "33", "1.5", "many", " 2"])
  assert read([url, token, #(name, value)]) == Error(config.Invalid(name))
}

pub fn bounded_workers_test() -> Nil {
  let name = "KUMONREN_ENGINE_CONCURRENCY"
  let assert Ok(defaults) = read([url, token])
  let assert Ok(one) = read([url, token, #(name, "1")])
  let assert Ok(most) = read([url, token, #(name, "32")])
  assert defaults.concurrency == 16
  assert one.concurrency == 1
  assert most.concurrency == 32
}

pub fn the_wait_for_another_launcher_is_off_by_default_test() -> Nil {
  let name = "KUMONREN_LAUNCHER_WAIT_SECONDS"
  let assert Ok(off) = read([url, token])
  let assert Ok(on) = read([url, token, #(name, "30")])
  assert off.launcher_wait_seconds == 0
  assert on.launcher_wait_seconds == 30
  use value <- list.each(["", "-1", "301", "long"])
  assert read([url, token, #(name, value)]) == Error(config.Invalid(name))
}

pub fn both_settings_are_needed_test() -> Nil {
  let assert Ok(settings) = read([url, token])
  assert settings.hub_url == "http://hub:4000"
  assert settings.engine_token == "synthetic"
  assert settings.steer_policy == agent_loop.skip_batches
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
  assert skip.steer_policy == agent_loop.skip_batches
  assert finish.steer_policy == agent_loop.finish_batches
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

/// A place in the secret store is not taken for the secret itself.
pub fn the_token_may_stay_in_the_secret_store_test() -> Nil {
  let name = "KUMONREN_ENGINE_TOKEN"
  let before = envoy.get(name)
  envoy.set(name, "vault:secret/data/kumonren/engine#token")
  let loaded = config.load()
  case before {
    Ok(value) -> envoy.set(name, value)
    Error(Nil) -> envoy.unset(name)
  }
  let assert Error(config.NotRead(_) as error) = loaded
  assert config.describe(error)
    == name
    <> " cannot be read from the secret store: KUMONREN_VAULT_ADDR is not set"
}

pub fn a_setting_that_nothing_reads_is_named_without_its_value_test() -> Nil {
  envoy.set("KUMONREN_ENGINE_TOKN", "secret")
  // Of the launcher.
  envoy.set("SANDBOX_HOST", "example.com")
  let warnings = config.warnings()
  envoy.unset("KUMONREN_ENGINE_TOKN")
  envoy.unset("SANDBOX_HOST")
  assert warnings == ["nothing reads the setting KUMONREN_ENGINE_TOKN"]
}
