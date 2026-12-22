//// The only place in the launcher that reads the environment.

import envoy
import gleam/int
import gleam/result
import gleam/string

pub type Config {
  Config(
    /// Bearer token of the hub.
    token: String,
    openshell_host: String,
    openshell_port: Int,
    /// Directory with `ca.crt`, `tls.crt` and `tls.key`.
    openshell_certificates: String,
    image: String,
    memory_mb: Int,
    cpus: Int,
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
  let number = fn(name, default) {
    case get(name) |> result.unwrap(int.to_string(default)) |> int.parse {
      Ok(number) if number > 0 -> Ok(number)
      _ -> Error(Invalid(name))
    }
  }
  use token <- result.try(required("LAUNCHER_TOKEN"))
  use token <- result.try(case string.length(token) >= token_minimum {
    True -> Ok(token)
    False -> Error(Invalid("LAUNCHER_TOKEN"))
  })
  use openshell_host <- result.try(required("OPENSHELL_HOST"))
  use openshell_port <- result.try(number("OPENSHELL_PORT", 8080))
  use openshell_certificates <- result.try(required("OPENSHELL_CERTIFICATES"))
  use image <- result.try(required("SANDBOX_IMAGE"))
  use memory_mb <- result.try(number("SANDBOX_MEMORY_MB", 1024))
  use cpus <- result.try(number("SANDBOX_CPUS", 1))
  use port <- result.map(number("PORT", 4100))
  let bind = get("BIND") |> result.unwrap("127.0.0.1")
  Config(
    token:,
    openshell_host:,
    openshell_port:,
    openshell_certificates:,
    image:,
    memory_mb:,
    cpus:,
    bind:,
    port:,
  )
}

pub fn describe(error: ConfigError) -> String {
  case error {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) -> name <> " has an invalid value"
  }
}
