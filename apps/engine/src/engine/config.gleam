//// The only place in the engine that reads the environment. It has no database
//// URL and no key of a provider: the engine needs neither.

import agent_loop
import envoy
import gleam/http/request
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import metrics
import secret_store
import setting_names

/// The settings of one engine process.
pub type Config {
  Config(
    /// Where the hub listens, without a trailing slash.
    hub_url: String,
    /// Bearer token with which the engine claims turns.
    engine_token: String,
    /// Whether the remaining tool batches end before a correction is applied.
    steer_policy: agent_loop.SteerPolicy,
    concurrency: Int,
    /// How long a command waits for another launcher when none answers. Zero
    /// for an installation with one launcher.
    launcher_wait_seconds: Int,
    /// Where probes and the operator ask, or nowhere.
    metrics_port: Option(Int),
    bind: String,
  )
}

/// The setting by its name. Its value is not told, because it may be a secret.
pub type ConfigError {
  Missing(name: String)
  Invalid(name: String)
  /// The setting names a place in the secret store, which did not give it.
  NotRead(secret_store.NotRead)
}

/// What is wrong with the names of the settings, without their values.
pub fn warnings() -> List(String) {
  setting_names.warnings(envoy.all(), ["KUMONREN_"])
}

/// Reads the environment of the process, and from the secret store of the company
/// what stays there.
pub fn load() -> Result(Config, ConfigError) {
  secret_store.settings(envoy.all(), apart: [])
  |> result.map_error(NotRead)
  |> result.try(read)
}

/// `get` gives the value of a variable, or none when it is not set.
pub fn read(get: fn(String) -> Option(String)) -> Result(Config, ConfigError) {
  let required = fn(name) {
    case get(name) {
      Some(value) if value != "" -> Ok(value)
      _ -> Error(Missing(name))
    }
  }
  use url <- result.try(required("KUMONREN_HUB_URL"))
  use _ <- result.try(
    request.to(url) |> result.replace_error(Invalid("KUMONREN_HUB_URL")),
  )
  use <- reject_slash(url)
  use engine_token <- result.try(required("KUMONREN_ENGINE_TOKEN"))
  let name = "KUMONREN_ENGINE_STEER_POLICY"
  let policy = case get(name) {
    None | Some("skip") -> Ok(agent_loop.skip_batches)
    Some("finish") -> Ok(agent_loop.finish_batches)
    Some(_) -> Error(Invalid(name))
  }
  use steer_policy <- result.try(policy)
  let limit = "KUMONREN_ENGINE_CONCURRENCY"
  let workers = case get(limit) {
    None -> Ok(16)
    Some(value) ->
      case int.parse(value) {
        Ok(n) if n >= 1 && n <= 32 -> Ok(n)
        _ -> Error(Invalid(limit))
      }
  }
  use concurrency <- result.try(workers)
  let wait = "KUMONREN_LAUNCHER_WAIT_SECONDS"
  let seconds = case get(wait) {
    None -> Ok(0)
    Some(value) ->
      case int.parse(value) {
        Ok(n) if n >= 0 && n <= 300 -> Ok(n)
        _ -> Error(Invalid(wait))
      }
  }
  use launcher_wait_seconds <- result.try(seconds)
  use metrics_port <- result.map(
    get("KUMONREN_METRICS_PORT")
    |> metrics.port
    |> result.replace_error(Invalid("KUMONREN_METRICS_PORT")),
  )
  let bind = get("BIND") |> option.unwrap("127.0.0.1")
  Config(
    hub_url: url,
    engine_token:,
    steer_policy:,
    concurrency:,
    launcher_wait_seconds:,
    metrics_port:,
    bind:,
  )
}

fn reject_slash(
  url: String,
  next: fn() -> Result(Config, ConfigError),
) -> Result(Config, ConfigError) {
  case string.ends_with(url, "/") {
    True -> Error(Invalid("KUMONREN_HUB_URL"))
    False -> next()
  }
}

/// For the log of a start that failed.
pub fn describe(error: ConfigError) -> String {
  case error {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) -> name <> " has an invalid value"
    NotRead(failure) -> secret_store.not_read_to_string(failure)
  }
}
