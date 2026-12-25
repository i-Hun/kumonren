//// The settings of sign-in at the provider of a company. `hub/config` reads the
//// environment and calls this with its reader.

import gleam/bool
import gleam/http
import gleam/http/request
import gleam/int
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
  /// The path belongs to another route of the hub.
  Served(name: String)
}

type Get =
  fn(String) -> Option(String)

const issuer_name = "KUMONREN_OIDC_ISSUER"

const public_url_name = "KUMONREN_PUBLIC_URL"

const client_names = [
  "KUMONREN_OIDC_CLIENT_ID", "KUMONREN_OIDC_CLIENT_SECRET", grant_secret_name,
]

/// Seals the grants with which the hub asks about people who are away.
const grant_secret_name = "KUMONREN_GRANT_SECRET"

const secret_minimum = 32

const scopes_name = "KUMONREN_OIDC_SCOPES"

/// `name=value` pairs, with a space between two.
const params_name = "KUMONREN_OIDC_PARAMS"

/// One `name=value`: the value may hold spaces.
const claim_name = "KUMONREN_OIDC_REQUIRED_CLAIM"

/// Parameters that the sign-in sets itself. One from a setting would replace what
/// protects it.
const own_params = [
  "client_id", "client_secret", "code_challenge", "code_challenge_method",
  "nonce", "redirect_uri", "request", "request_uri", "response_mode",
  "response_type", "scope", "state",
]

const callback_name = "KUMONREN_OIDC_CALLBACK_PATH"

const callback_default = "/auth/callback"

/// What a segment of a path holds without an escape (RFC 3986).
const unreserved =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"

/// Nothing set means one local user. With a part of the settings the hub does not
/// start: it must not fall back to the local user in silence. An empty value
/// counts as not set, because Compose passes those. `KUMONREN_PUBLIC_URL` alone is
/// no part of them: the local user needs it too, to connect accounts.
pub fn read(get: Get) -> Result(Option(people.Settings), Problem) {
  let get = filled(get, _)
  let set =
    list.filter(
      [scopes_name, params_name, claim_name, callback_name, ..client_names],
      fn(name) { option.is_some(get(name)) },
    )
  case get(issuer_name), set {
    None, [] -> Ok(None)
    None, _ -> Error(Missing(issuer_name))
    Some(issuer), _ -> settings(get, issuer) |> result.map(Some)
  }
}

fn filled(get: Get, name: String) -> Option(String) {
  case get(name) {
    Some("") | None -> None
    Some(value) -> Some(value)
  }
}

/// The address of the hub for a browser, without a slash at the end. Only on this
/// computer it may be plain HTTP.
pub fn public_url(get: Get) -> Result(Option(String), Problem) {
  case filled(get, public_url_name) {
    None -> Ok(None)
    Some(url) -> {
      let local =
        string.starts_with(url, "http://localhost:")
        && result.is_ok(int.parse(string.drop_start(url, 17)))
      case local || { is_address(url) && path_of(url) == "" } {
        True -> Ok(Some(url))
        False -> Error(Invalid(public_url_name))
      }
    }
  }
}

fn settings(get: Get, issuer: String) -> Result(people.Settings, Problem) {
  use <- bool.guard(!is_address(issuer), Error(Invalid(issuer_name)))
  use values <- result.try(
    list.try_map(list.append(client_names, [public_url_name]), fn(name) {
      get(name) |> option.to_result(Missing(name))
    }),
  )
  let scopes =
    get(scopes_name)
    |> option.unwrap("")
    |> string.split(" ")
    |> list.filter(fn(scope) { scope != "" })
  case values {
    [client_id, client_secret, grant_secret, public_url] -> {
      use <- bool.guard(
        !is_address(public_url) || path_of(public_url) != "",
        Error(Invalid(public_url_name)),
      )
      use <- bool.guard(
        string.length(grant_secret) < secret_minimum
          || grant_secret == client_secret,
        Error(Invalid(grant_secret_name)),
      )
      use path <- result.try(callback(get))
      use params <- result.try(params(get))
      use required_claim <- result.try(required_claim(get))
      Ok(people.Settings(
        issuer:,
        client_id:,
        client_secret:,
        redirect_uri: public_url <> path,
        scopes:,
        params:,
        required_claim:,
        grant_secret:,
      ))
    }
    _ -> Error(Missing(issuer_name))
  }
}

fn params(get: Get) -> Result(List(#(String, String)), Problem) {
  let given =
    get(params_name)
    |> option.unwrap("")
    |> string.split(" ")
    |> list.filter(fn(param) { param != "" })
    |> list.map(pair)
    |> option.all
  case given {
    Some(params) -> {
      let names = list.map(params, fn(param) { param.0 })
      let own = list.any(names, list.contains(own_params, _))
      case own || list.unique(names) != names {
        True -> Error(Invalid(params_name))
        False -> Ok(params)
      }
    }
    None -> Error(Invalid(params_name))
  }
}

fn required_claim(get: Get) -> Result(Option(#(String, String)), Problem) {
  case get(claim_name) {
    None -> Ok(None)
    Some(claim) ->
      pair(claim)
      |> option.map(Some)
      |> option.to_result(Invalid(claim_name))
  }
}

fn pair(text: String) -> Option(#(String, String)) {
  case string.split_once(text, "=") {
    Ok(#(name, value)) if name != "" && value != "" -> Some(#(name, value))
    Ok(_) | Error(_) -> None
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
