//// The Airflows of the company that the hub serves as MCP servers (ADR-0082).
//// `hub/config` reads the environment and calls this with its reader.

import airflow.{type Installation, Installation}
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/base_url
import hub/company.{type Problem, Invalid, Missing, Served}
import hub/mcp/settings
import hub/routes

const setting_name = "KUMONREN_AIRFLOW"

/// Of the name of a server in the catalog.
const name_characters = "abcdefghijklmnopqrstuvwxyz0123456789-"

/// A JSON list, one object for each Airflow: `name`, `version` (2 or 3), `url`,
/// `publicUrl` and, unless it is the usual one, `loginPath`. Nothing set means
/// none. The settings of the gateway to MCP servers are checked in `mcp/settings`.
pub fn read(
  get: fn(String) -> Option(String),
) -> Result(airflow.Servers, Problem) {
  let filled = fn(name) { get(name) |> option.unwrap("") }
  use installations <- result.try(case filled(setting_name) {
    "" -> Ok([])
    text ->
      json.parse(text, decode.list(decoder()))
      |> result.replace_error(Invalid(setting_name))
  })
  use <- bool.guard(
    installations == [],
    Ok(airflow.servers([], callback: "", secret: "")),
  )
  let names = list.map(installations, fn(one) { one.name })
  use <- bool.guard(list.unique(names) != names, Error(Invalid(setting_name)))
  use _ <- result.try(list.try_each(installations, check))
  let secret = filled(settings.secret_name)
  use <- bool.guard(secret == "", Error(Missing(settings.secret_name)))
  use public_url <- result.try(company.public_url(get))
  case public_url {
    None -> Error(Missing(company.public_url_name))
    Some(url) ->
      installations
      |> airflow.servers(callback: url <> settings.callback_path, secret:)
      |> accepting(filled(settings.previous_name))
      |> Ok
  }
}

/// While the secret is being changed, what the one before has sealed still opens.
fn accepting(servers: airflow.Servers, previous: String) -> airflow.Servers {
  case previous {
    "" -> servers
    _ -> airflow.accepting(servers, previous)
  }
}

fn decoder() -> Decoder(Installation) {
  use name <- decode.field("name", decode.string)
  use #(version, login) <- decode.field("version", {
    use number <- decode.then(decode.int)
    case number {
      2 -> decode.success(#(airflow.two, "/login/"))
      3 -> decode.success(#(airflow.three, "/auth/login/"))
      _ -> decode.failure(#(airflow.three, ""), "2 or 3")
    }
  })
  use url <- decode.field("url", decode.string)
  use public_url <- decode.field("publicUrl", decode.string)
  use login_path <- decode.optional_field("loginPath", login, decode.string)
  decode.success(Installation(name:, version:, url:, public_url:, login_path:))
}

fn check(one: Installation) -> Result(Nil, Problem) {
  let Installation(name:, url:, public_url:, login_path:, ..) = one
  let is_name =
    name != ""
    && list.all(string.to_graphemes(name), string.contains(name_characters, _))
  use <- bool.guard(
    !is_name || !string.starts_with(login_path, "/"),
    Error(Invalid(setting_name)),
  )
  use _ <- result.try(base_url.check(url, or: Invalid(setting_name)))
  use _ <- result.try(base_url.check(public_url, or: Invalid(setting_name)))
  // The hub looks at its own paths first.
  let path =
    uri.parse(public_url)
    |> result.map(fn(address) { uri.path_segments(address.path) })
    |> result.unwrap([])
    |> list.append(["kumonren", name, "authorize"])
  case routes.find(path) {
    Some(_) -> Error(Served(setting_name))
    None -> Ok(Nil)
  }
}
