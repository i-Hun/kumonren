//// The settings of sign-in at the provider of a company. `hub/config` reads the
//// environment and calls this with its reader.

import gleam/bool
import gleam/http
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/routes
import people

/// The setting that is wrong. Its value is not told, because it may be a
/// secret.
pub type Problem {
  Missing(name: String)
  Invalid(name: String)
  /// The path belongs to another page of the hub.
  Served(name: String)
}

type Get =
  fn(String) -> Option(String)

const issuer_name = "KUMOREN_OIDC_ISSUER"

const others = [
  "KUMOREN_OIDC_CLIENT_ID", "KUMOREN_OIDC_CLIENT_SECRET", "KUMOREN_PUBLIC_URL",
  grant_secret_name,
]

/// Seals the grants with which the hub asks about people who are away.
const grant_secret_name = "KUMOREN_GRANT_SECRET"

const secret_minimum = 32

const scopes_name = "KUMOREN_OIDC_SCOPES"

const callback_name = "KUMOREN_OIDC_CALLBACK_PATH"

const callback_default = "/auth/callback"

/// What a segment of a path holds without an escape (RFC 3986).
const unreserved =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"

/// Nothing set means one local user. With a part of the settings the hub does not
/// start: it must not fall back to the local user in silence. An empty value
/// counts as not set, because Compose passes those.
pub fn read(get: Get) -> Result(Option(people.Settings), Problem) {
  let get = fn(name) {
    case get(name) {
      Some("") | None -> None
      Some(value) -> Some(value)
    }
  }
  let set =
    list.filter([scopes_name, callback_name, ..others], fn(name) {
      option.is_some(get(name))
    })
  case get(issuer_name), set {
    None, [] -> Ok(None)
    None, _ -> Error(Missing(issuer_name))
    Some(issuer), _ -> settings(get, issuer) |> result.map(Some)
  }
}

fn settings(get: Get, issuer: String) -> Result(people.Settings, Problem) {
  use <- bool.guard(!is_address(issuer), Error(Invalid(issuer_name)))
  use values <- result.try(
    list.try_map(others, fn(name) {
      get(name) |> option.to_result(Missing(name))
    }),
  )
  let scopes =
    get(scopes_name)
    |> option.unwrap("")
    |> string.split(" ")
    |> list.filter(fn(scope) { scope != "" })
  case values {
    [client_id, client_secret, public_url, grant_secret] -> {
      use <- bool.guard(
        !is_address(public_url) || path_of(public_url) != "",
        Error(Invalid("KUMOREN_PUBLIC_URL")),
      )
      use <- bool.guard(
        string.length(grant_secret) < secret_minimum
          || grant_secret == client_secret,
        Error(Invalid(grant_secret_name)),
      )
      use path <- result.try(callback(get))
      Ok(people.Settings(
        issuer:,
        client_id:,
        client_secret:,
        redirect_uri: public_url <> path,
        scopes:,
        grant_secret:,
      ))
    }
    _ -> Error(Missing(issuer_name))
  }
}

/// The secrets of the hub with the one of the company, which may not be among
/// `others`: who has one of them must not open the grants.
pub fn secrets(
  company: Option(people.Settings),
  others: List(String),
) -> Result(List(String), Problem) {
  case company {
    None -> Ok(others)
    Some(settings) -> {
      let secret = settings.grant_secret
      use <- bool.guard(
        list.contains(others, secret),
        Error(Invalid(grant_secret_name)),
      )
      Ok([secret, ..others])
    }
  }
}

/// A slash at the end stays: the provider compares the whole address.
fn callback(get: Get) -> Result(String, Problem) {
  let path = get(callback_name) |> option.unwrap(callback_default)
  use segments <- result.try(
    plain_segments(path) |> option.to_result(Invalid(callback_name)),
  )
  case routes.find(segments) {
    Some(_) -> Error(Served(callback_name))
    None -> Ok(path)
  }
}

fn plain_segments(path: String) -> Option(List(String)) {
  let path = case string.ends_with(path, "/") {
    True -> string.drop_end(path, 1)
    False -> path
  }
  case string.split(path, "/") {
    ["", first, ..rest] ->
      case list.all([first, ..rest], is_plain) {
        True -> Some([first, ..rest])
        False -> None
      }
    _ -> None
  }
}

fn is_plain(segment: String) -> Bool {
  segment != ""
  && segment != "."
  && segment != ".."
  && list.all(string.to_graphemes(segment), string.contains(unreserved, _))
}

/// The segments of the path where the provider sends the browser back.
pub fn callback_path(settings: Option(people.Settings)) -> List(String) {
  case settings {
    Some(settings) -> path_of(settings.redirect_uri)
    None -> callback_default
  }
  |> string.split("/")
  |> list.filter(fn(segment) { segment != "" })
}

/// HTTPS only: a password, a code or a cookie would go in the open otherwise.
fn is_address(url: String) -> Bool {
  case request.to(url) {
    Ok(parts) ->
      parts.scheme == http.Https
      && parts.host != ""
      && parts.query == None
      && !string.contains(url, "#")
      && !string.contains(url, "@")
    Error(Nil) -> False
  }
}

fn path_of(url: String) -> String {
  request.to(url) |> result.map(fn(parts) { parts.path }) |> result.unwrap("")
}
