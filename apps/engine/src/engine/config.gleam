//// The only place in the engine that reads the environment. It has no database
//// URL and no key of a provider: the engine needs neither.

import envoy
import gleam/http/request
import gleam/int
import gleam/option.{type Option}
import gleam/result
import gleam/string
import metrics

pub type Config {
  Config(
    /// Where the hub listens, without a trailing slash.
    hub_url: String,
    /// Bearer token with which the engine claims turns.
    engine_token: String,
    /// Finish the remaining tool batches before applying a correction.
    finish_batches: Bool,
    concurrency: Int,
    /// Where probes and the operator ask, or nowhere.
    metrics_port: Option(Int),
    bind: String,
  )
}

pub type ConfigError {
  Missing(name: String)
  Invalid(name: String)
}

pub fn load() -> Result(Config, ConfigError) {
  read(envoy.get)
}

pub fn read(
  get: fn(String) -> Result(String, Nil),
) -> Result(Config, ConfigError) {
  let required = fn(name) {
    case get(name) {
      Ok(value) if value != "" -> Ok(value)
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
    Error(Nil) | Ok("skip") -> Ok(False)
    Ok("finish") -> Ok(True)
    Ok(_) -> Error(Invalid(name))
  }
  use finish_batches <- result.try(policy)
  let limit = "KUMONREN_ENGINE_CONCURRENCY"
  let workers = case get(limit) {
    Error(Nil) -> Ok(2)
    Ok(value) ->
      case int.parse(value) {
        Ok(n) if n >= 1 && n <= 8 -> Ok(n)
        _ -> Error(Invalid(limit))
      }
  }
  use concurrency <- result.try(workers)
  use metrics_port <- result.map(
    get("KUMONREN_METRICS_PORT")
    |> metrics.port
    |> result.replace_error(Invalid("KUMONREN_METRICS_PORT")),
  )
  let bind = get("BIND") |> result.unwrap("127.0.0.1")
  Config(
    hub_url: url,
    engine_token:,
    finish_batches:,
    concurrency:,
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

pub fn describe(error: ConfigError) -> String {
  case error {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) -> name <> " has an invalid value"
  }
}
