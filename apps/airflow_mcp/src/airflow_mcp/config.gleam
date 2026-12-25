//// The only place in this application that reads the environment.

import airflow_mcp/airflow.{type Version}
import envoy
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri

pub type Config {
  Config(
    version: Version,
    /// Where this server reaches Airflow. No person sees it.
    airflow_url: String,
    /// The path of Airflow at the address that people open, or nothing.
    base_path: String,
    /// Where Airflow begins a sign-in, without `base_path`.
    login_path: String,
    /// The address of the hub that people open. Codes go nowhere else.
    hub_url: String,
    /// Seals the sessions that the hub keeps.
    secret: String,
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
  read(fn(name) { envoy.get(name) |> option.from_result })
}

/// `get` gives the value of a variable, or none when it is not set.
pub fn read(get: fn(String) -> Option(String)) -> Result(Config, ConfigError) {
  let required = fn(name) { get(name) |> option.to_result(Missing(name)) }
  let address = fn(name) {
    use value <- result.try(required(name))
    path_of(value)
    |> option.map(fn(path) { #(value, path) })
    |> option.to_result(Invalid(name))
  }
  use version <- result.try(required("AIRFLOW_VERSION"))
  use #(version, login) <- result.try(case version {
    "2" -> Ok(#(airflow.Two, "/login/"))
    "3" -> Ok(#(airflow.Three, "/auth/login/"))
    _ -> Error(Invalid("AIRFLOW_VERSION"))
  })
  use #(airflow_url, _) <- result.try(address("AIRFLOW_URL"))
  use #(_, base_path) <- result.try(address("AIRFLOW_PUBLIC_URL"))
  use #(hub_url, _) <- result.try(address("KUMONREN_PUBLIC_URL"))
  let login_path = get("AIRFLOW_LOGIN_PATH") |> option.unwrap(login)
  use <- bool.guard(
    !string.starts_with(login_path, "/"),
    Error(Invalid("AIRFLOW_LOGIN_PATH")),
  )
  use secret <- result.try(required("AIRFLOW_MCP_SECRET"))
  use <- bool.guard(
    string.length(secret) < secret_minimum,
    Error(Invalid("AIRFLOW_MCP_SECRET")),
  )
  use port <- result.map(
    case get("PORT") |> option.unwrap("4200") |> int.parse {
      Ok(port) if port > 0 -> Ok(port)
      _ -> Error(Invalid("PORT"))
    },
  )
  let bind = get("BIND") |> option.unwrap("127.0.0.1")
  Config(
    version:,
    airflow_url:,
    base_path:,
    login_path:,
    hub_url:,
    secret:,
    bind:,
    port:,
  )
}

/// Paths are appended to these addresses.
fn path_of(url: String) -> Option(String) {
  case uri.parse(url) {
    Ok(uri.Uri(
      scheme: Some(scheme),
      host: Some(host),
      path:,
      userinfo: None,
      query: None,
      fragment: None,
      ..,
    ))
      if scheme == "http" || scheme == "https"
    -> {
      use <- bool.guard(host == "" || string.ends_with(url, "/"), None)
      Some(path)
    }
    _ -> None
  }
}

pub fn describe(error: ConfigError) -> String {
  case error {
    Missing(name:) -> name <> " is not set"
    Invalid(name:) -> name <> " has an invalid value"
  }
}
