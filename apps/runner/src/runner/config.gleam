//// The only place in the runner that reads the environment.

import envoy
import gleam/int
import gleam/result
import gleam/string

pub type Config {
  Config(
    /// Bearer token of this sandbox.
    token: String,
    /// Path of `run-command.sh`.
    script: String,
    /// Where commands start.
    directory: String,
    bind: String,
    port: Int,
  )
}

pub type ConfigError {
  Missing(name: String)
  Invalid(name: String)
}

const token_minimum = 32

pub fn load() -> Result(Config, ConfigError) {
  read(envoy.get)
}

pub fn read(
  get: fn(String) -> Result(String, Nil),
) -> Result(Config, ConfigError) {
  let required = fn(name) { get(name) |> result.replace_error(Missing(name)) }
  use token <- result.try(required("SANDBOX_TOKEN"))
  use token <- result.try(case string.length(token) >= token_minimum {
    True -> Ok(token)
    False -> Error(Invalid("SANDBOX_TOKEN"))
  })
  use script <- result.try(required("RUN_COMMAND"))
  use directory <- result.try(required("WORK_DIRECTORY"))
  use port <- result.map(case get("PORT") {
    Ok(port) -> int.parse(port) |> result.replace_error(Invalid("PORT"))
    Error(Nil) -> Ok(8080)
  })
  let bind = get("BIND") |> result.unwrap("127.0.0.1")
  Config(token:, script:, directory:, bind:, port:)
}

pub fn describe(error: ConfigError) -> String {
  case error {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) -> name <> " has an invalid value"
  }
}
