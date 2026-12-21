//// The only place in the hub that reads the environment.

import envoy
import gleam/int
import gleam/result
import gleam/string

pub type Config {
  Config(
    database_url: String,
    /// Bearer token of the single local user, until sign-in exists.
    access_token: String,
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
  use database_url <- result.try(required("DATABASE_URL"))
  use access_token <- result.try(required("KUMOREN_TOKEN"))
  use access_token <- result.try(
    case string.length(access_token) >= token_minimum {
      True -> Ok(access_token)
      False -> Error(Invalid("KUMOREN_TOKEN"))
    },
  )
  use port <- result.map(case get("PORT") {
    Ok(port) -> int.parse(port) |> result.replace_error(Invalid("PORT"))
    Error(Nil) -> Ok(4000)
  })
  let bind = get("BIND") |> result.unwrap("127.0.0.1")
  Config(database_url:, access_token:, bind:, port:)
}

pub fn describe(error: ConfigError) -> String {
  case error {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) -> name <> " has an invalid value"
  }
}
