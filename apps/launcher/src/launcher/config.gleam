//// The only place in the launcher that reads the environment.

import envoy
import gleam/int
import gleam/result
import gleam/string

pub type Config {
  Config(
    /// Bearer token of the hub.
    token: String,
    /// Tokens of sandboxes are made from it.
    sandbox_secret: String,
    docker_address: String,
    image: String,
    network: String,
    memory_mb: Int,
    cpus: Int,
    processes: Int,
    bind: String,
    port: Int,
  )
}

pub type ConfigError {
  Missing(name: String)
  Invalid(name: String)
}

const secret_minimum = 32

pub fn load() -> Result(Config, ConfigError) {
  read(envoy.get)
}

pub fn read(
  get: fn(String) -> Result(String, Nil),
) -> Result(Config, ConfigError) {
  use token <- result.try(secret(get, "LAUNCHER_TOKEN"))
  use sandbox_secret <- result.try(secret(get, "SANDBOX_SECRET"))
  use docker_address <- result.try(required(get, "DOCKER_ADDRESS"))
  use image <- result.try(required(get, "SANDBOX_IMAGE"))
  use network <- result.try(required(get, "SANDBOX_NETWORK"))
  use memory_mb <- result.try(number(get, "SANDBOX_MEMORY_MB"))
  use cpus <- result.try(number(get, "SANDBOX_CPUS"))
  use processes <- result.try(number(get, "SANDBOX_PROCESSES"))
  use port <- result.map(case get("PORT") {
    Ok(_) -> number(get, "PORT")
    Error(Nil) -> Ok(4100)
  })
  let bind = get("BIND") |> result.unwrap("127.0.0.1")
  Config(
    token:,
    sandbox_secret:,
    docker_address:,
    image:,
    network:,
    memory_mb:,
    cpus:,
    processes:,
    bind:,
    port:,
  )
}

fn required(
  get: fn(String) -> Result(String, Nil),
  name: String,
) -> Result(String, ConfigError) {
  get(name) |> result.replace_error(Missing(name))
}

fn secret(
  get: fn(String) -> Result(String, Nil),
  name: String,
) -> Result(String, ConfigError) {
  use value <- result.try(required(get, name))
  case string.length(value) >= secret_minimum {
    True -> Ok(value)
    False -> Error(Invalid(name))
  }
}

fn number(
  get: fn(String) -> Result(String, Nil),
  name: String,
) -> Result(Int, ConfigError) {
  use value <- result.try(required(get, name))
  case int.parse(value) {
    Ok(number) if number > 0 -> Ok(number)
    _ -> Error(Invalid(name))
  }
}

pub fn describe(error: ConfigError) -> String {
  case error {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) -> name <> " has an invalid value"
  }
}
