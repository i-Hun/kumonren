//// The only place in the hub that reads the environment.

import approvals
import envoy
import gleam/bool
import gleam/http/request
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company
import hub/gateway
import hub/image_setting
import hub/mattermost/settings as mattermost_settings
import hub/mcp/settings as mcp_settings
import hub/model_profile.{type ModelProfile}
import hub/model_retry
import hub/reports
import hub/traces/settings as traces_settings
import hub/turn_key_setting
import hub/web_ui
import identity
import models
import people

pub type Launcher {
  Launcher(url: String, token: String)
}

pub type Config {
  Config(
    database_url: String,
    /// Bearer token of the local user.
    access_token: String,
    /// Where the people of a company sign in. Without it the browser too takes
    /// the token of the local user.
    company: Option(people.Settings),
    /// Bearer token with which an engine claims turns.
    engine_token: String,
    /// Signs the token of one turn, and accepts one more key while keys change.
    turn_key: identity.SigningKey,
    turn_seconds: Int,
    /// How long a claimed turn stays with an engine that is silent.
    claim_seconds: Int,
    /// The one allowed model and its price.
    model: String,
    /// How much the personal agent guides that model.
    model_profile: ModelProfile,
    /// Its price, and how many tokens one image takes if it sees images.
    route: models.Route,
    /// What a model request may hold: the context of the model without the
    /// room for its answer. A byte counts as a token.
    input_tokens: Int,
    /// The OpenAI-compatible endpoint that serves the model.
    provider: models.Provider,
    budget_micro: Int,
    turn_limit_micro: Int,
    /// Model requests of one turn.
    turn_request_limit: Int,
    /// How often and how long a refused model request may be sent again.
    retry: models.Policy,
    /// The files of the two reports to compare, or none.
    report_files: List(String),
    launcher: Option(Launcher),
    web_ui: Option(web_ui.Ui),
    /// Where the `send` tool posts, or no such tool.
    send_url: Option(String),
    approval_seconds: Int,
    mattermost: Option(mattermost_settings.Settings),
    mcp: Option(mcp_settings.Settings),
    /// Where the traces of ended turns go.
    traces: Option(traces_settings.Settings),
    bind: String,
    port: Int,
  )
}

pub type ConfigError {
  Missing(name: String)
  Invalid(name: String)
  TooLow(name: String, needed: Int)
  Served(name: String)
}

const token_minimum = 32

/// The longest lifetime that `identity` issues.
const turn_seconds_maximum = 900

const claim_seconds_default = 60

/// A renewal comes every third of it, and that takes at least a second.
const claim_seconds_minimum = 3

const claim_seconds_maximum = 900

/// Room for the tools, the task and a few steps beside the answer.
const input_tokens_minimum = 8192

/// A request is JSON inside JSON, at most twice as long, and has to stay under
/// the body limit of the engine routes.
const context_tokens_maximum = 450_000

/// The engine waits longer than this for the answer of the hub.
const model_seconds_maximum = 600

type Get =
  fn(String) -> Result(String, Nil)

/// A command that does its work and ends needs no service credentials or current
/// model settings.
pub fn command_database() -> Result(String, String) {
  required(envoy.get, "DATABASE_URL") |> result.map_error(describe)
}

pub fn command_mcp_secret() -> Result(String, String) {
  mcp_settings.secret(envoy.get)
}

fn problem(problem: company.Problem) -> ConfigError {
  case problem {
    company.Missing(name:) -> Missing(name:)
    company.Invalid(name:) -> Invalid(name:)
    company.Served(name:) -> Served(name:)
  }
}

pub fn load() -> Result(Config, ConfigError) {
  read(envoy.get)
}

pub fn read(get: Get) -> Result(Config, ConfigError) {
  use database_url <- result.try(required(get, "DATABASE_URL"))
  use access_token <- result.try(token(get, "KUMOREN_TOKEN"))
  use company <- result.try(company.read(get) |> result.map_error(problem))
  use engine_token <- result.try(token(get, "KUMOREN_ENGINE_TOKEN"))
  // One secret for both would let the user act as an engine.
  use _ <- result.try(case engine_token == access_token {
    True -> Error(Invalid("KUMOREN_ENGINE_TOKEN"))
    False -> Ok(Nil)
  })
  use #(turn_key, secrets) <- result.try(
    turn_key_setting.read(get, [access_token, engine_token])
    |> result.map_error(problem),
  )
  use turn_seconds <- result.try(seconds(
    get,
    "KUMOREN_TURN_SECONDS",
    default: turn_seconds_maximum,
    from: 1,
    to: turn_seconds_maximum,
  ))
  use claim_seconds <- result.try(seconds(
    get,
    "KUMOREN_CLAIM_SECONDS",
    default: claim_seconds_default,
    from: claim_seconds_minimum,
    to: claim_seconds_maximum,
  ))
  use approval_seconds <- result.try(seconds(
    get,
    "KUMOREN_APPROVAL_SECONDS",
    default: 3600,
    from: 1,
    to: approvals.max_ttl_seconds,
  ))
  use send_url <- result.try(
    gateway.url(get("KUMOREN_SEND_URL"))
    |> result.replace_error(Invalid("KUMOREN_SEND_URL")),
  )
  use model <- result.try(required(get, "KUMOREN_MODEL"))
  use model_profile <- result.try(profile(get))
  use route <- result.try(route(get, model))
  use input_tokens <- result.try(input_tokens(get))
  use route <- result.try(
    image_setting.read(get("KUMOREN_MODEL_IMAGE_TOKENS"), route, input_tokens)
    |> result.replace_error(Invalid("KUMOREN_MODEL_IMAGE_TOKENS")),
  )
  use timeout_seconds <- result.try(model_timeout_seconds(get))
  use launcher <- result.try(launcher(get, secrets))
  let secrets = case launcher {
    Some(launcher) -> [launcher.token, ..secrets]
    None -> secrets
  }
  use provider <- result.try(provider(get, secrets, timeout_seconds))
  use retry <- result.try(
    model_retry.policy(timeout_seconds)
    |> result.replace_error(Invalid("KUMOREN_MODEL_TIMEOUT_SECONDS")),
  )
  use mattermost <- result.try(
    mattermost_settings.read(get) |> result.map_error(Invalid),
  )
  use traces <- result.try(
    traces_settings.read(get) |> result.map_error(Invalid),
  )
  use mcp <- result.try(
    mcp_settings.read(get, secrets) |> result.map_error(problem),
  )
  let limit = limit(get, _, models.smallest_request_micro(route))
  use budget_micro <- result.try(limit("KUMOREN_BUDGET_MICRO"))
  use turn_limit_micro <- result.try(limit("KUMOREN_TURN_LIMIT_MICRO"))
  use turn_request_limit <- result.try(positive(
    get,
    "KUMOREN_TURN_REQUEST_LIMIT",
  ))
  use report_files <- result.try(
    reports.pair(get, "KUMOREN_REPORT_A", "KUMOREN_REPORT_B")
    |> result.map_error(fn(problem) {
      case problem {
        reports.NotSet(name) -> Missing(name)
        reports.SameName(name) -> Invalid(name)
      }
    }),
  )
  use web_ui <- result.try(
    web_ui.setting(get("KUMOREN_UI_DIR"))
    |> result.replace_error(Invalid("KUMOREN_UI_DIR")),
  )
  use port <- result.map(case get("PORT") {
    Ok(port) -> int.parse(port) |> result.replace_error(Invalid("PORT"))
    Error(Nil) -> Ok(4000)
  })
  let bind = get("BIND") |> result.unwrap("127.0.0.1")
  Config(
    database_url:,
    access_token:,
    company:,
    engine_token:,
    turn_key:,
    turn_seconds:,
    claim_seconds:,
    model:,
    model_profile:,
    route:,
    input_tokens:,
    provider:,
    budget_micro:,
    turn_limit_micro:,
    turn_request_limit:,
    retry:,
    report_files:,
    launcher:,
    web_ui:,
    send_url:,
    approval_seconds:,
    mattermost:,
    mcp:,
    traces:,
    bind:,
    port:,
  )
}

fn launcher(
  get: Get,
  other_secrets: List(String),
) -> Result(Option(Launcher), ConfigError) {
  let name = "KUMOREN_LAUNCHER_URL"
  case get(name) {
    Error(Nil) -> Ok(None)
    Ok(url) -> {
      use base <- result.try(
        request.to(url) |> result.replace_error(Invalid(name)),
      )
      use <- bool.guard(
        when: base.host == ""
          || base.query != None
          || string.contains(url, "#")
          || string.ends_with(url, "/"),
        return: Error(Invalid(name)),
      )
      use secret <- result.try(token(get, "LAUNCHER_TOKEN"))
      case list.contains(other_secrets, secret) {
        True -> Error(Invalid("LAUNCHER_TOKEN"))
        False -> Ok(Some(Launcher(url, secret)))
      }
    }
  }
}

fn required(get: Get, name: String) -> Result(String, ConfigError) {
  get(name) |> result.replace_error(Missing(name))
}

fn token(get: Get, name: String) -> Result(String, ConfigError) {
  use value <- result.try(required(get, name))
  case string.length(value) >= token_minimum {
    True -> Ok(value)
    False -> Error(Invalid(name))
  }
}

fn positive(get: Get, name: String) -> Result(Int, ConfigError) {
  use value <- result.try(required(get, name))
  case int.parse(value) {
    Ok(number) if number > 0 -> Ok(number)
    _ -> Error(Invalid(name))
  }
}

/// A lower limit would refuse the first model request of every turn.
fn limit(get: Get, name: String, needed: Int) -> Result(Int, ConfigError) {
  use value <- result.try(positive(get, name))
  use <- bool.guard(value < needed, Error(TooLow(name:, needed:)))
  Ok(value)
}

fn seconds(
  get: Get,
  name: String,
  default default: Int,
  from minimum: Int,
  to maximum: Int,
) -> Result(Int, ConfigError) {
  case get(name) {
    Error(Nil) -> Ok(default)
    Ok(_) -> {
      use seconds <- result.try(positive(get, name))
      case seconds >= minimum && seconds <= maximum {
        True -> Ok(seconds)
        False -> Error(Invalid(name))
      }
    }
  }
}

fn profile(get: Get) -> Result(ModelProfile, ConfigError) {
  let name = "KUMOREN_MODEL_PROFILE"
  use value <- result.try(required(get, name))
  model_profile.read(value) |> result.replace_error(Invalid(name))
}

/// Prices are microdollars per million tokens. None of them has a default.
fn route(get: Get, model: String) -> Result(models.Route, ConfigError) {
  use price_version <- result.try(required(get, "KUMOREN_PRICE_VERSION"))
  use input_price <- result.try(positive(get, "KUMOREN_INPUT_PRICE"))
  use output_price <- result.try(positive(get, "KUMOREN_OUTPUT_PRICE"))
  use max_output_tokens <- result.try(positive(get, "KUMOREN_MAX_OUTPUT_TOKENS"))
  models.route(
    name: model,
    price_version:,
    input_price:,
    output_price:,
    max_output_tokens:,
  )
  |> result.map_error(fn(invalid) {
    case invalid.field {
      "price_version" -> Invalid("KUMOREN_PRICE_VERSION")
      _ -> Invalid("KUMOREN_MODEL")
    }
  })
}

fn input_tokens(get: Get) -> Result(Int, ConfigError) {
  use context <- result.try(positive(get, "KUMOREN_CONTEXT_TOKENS"))
  use output <- result.try(positive(get, "KUMOREN_MAX_OUTPUT_TOKENS"))
  let input = context - output
  case input >= input_tokens_minimum && context <= context_tokens_maximum {
    True -> Ok(input)
    False -> Error(Invalid("KUMOREN_CONTEXT_TOKENS"))
  }
}

fn model_timeout_seconds(get: Get) -> Result(Int, ConfigError) {
  use seconds <- result.try(positive(get, "KUMOREN_MODEL_TIMEOUT_SECONDS"))
  use <- bool.guard(
    when: seconds > model_seconds_maximum,
    return: Error(Invalid("KUMOREN_MODEL_TIMEOUT_SECONDS")),
  )
  Ok(seconds)
}

/// The key of the provider is its own secret: the engine must not hold it.
fn provider(
  get: Get,
  other_secrets: List(String),
  timeout_seconds: Int,
) -> Result(models.Provider, ConfigError) {
  use url <- result.try(required(get, "KUMOREN_MODEL_URL"))
  use key <- result.try(required(get, "KUMOREN_MODEL_KEY"))
  use <- bool.guard(
    when: list.contains(other_secrets, key),
    return: Error(Invalid("KUMOREN_MODEL_KEY")),
  )
  models.openai_provider(url:, key:, timeout_ms: timeout_seconds * 1000)
  |> result.map_error(fn(invalid) {
    case invalid.field {
      "url" -> Invalid("KUMOREN_MODEL_URL")
      "key" -> Invalid("KUMOREN_MODEL_KEY")
      _ -> Invalid("KUMOREN_MODEL_TIMEOUT_SECONDS")
    }
  })
}

pub fn describe(error: ConfigError) -> String {
  case error {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) -> name <> " has an invalid value"
    TooLow(name:, needed:) ->
      name
      <> " is too low for any turn: one model request may cost "
      <> int.to_string(needed)
      <> " microdollars"
    Served(name:) -> name <> " is a path that the hub already serves"
  }
}
