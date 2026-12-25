//// The settings of sign-in at the provider of a company and of who may enter.
//// `hub/config` reads the environment and calls this with its reader.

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

pub type Problem {
  Missing(name: String)
  Invalid(name: String)
  /// The path belongs to another page of the hub.
  Served(name: String)
}

pub type Company {
  Company(settings: people.Settings, door: people.Door)
}

type Get =
  fn(String) -> Result(String, Nil)

const issuer_name = "KUMOREN_OIDC_ISSUER"

const public_url_name = "KUMOREN_PUBLIC_URL"

const client_names = [
  "KUMOREN_OIDC_CLIENT_ID", "KUMOREN_OIDC_CLIENT_SECRET", grant_secret_name,
]

/// Seals the grants with which the hub asks about people who are away.
const grant_secret_name = "KUMOREN_GRANT_SECRET"

const secret_minimum = 32

const scopes_name = "KUMOREN_OIDC_SCOPES"

const admission_name = "KUMOREN_ADMISSION"

const first_administrator_name = "KUMOREN_FIRST_ADMINISTRATOR"

pub fn provider(company: Option(Company)) -> Option(people.Provider) {
  option.map(company, fn(company) { people.provider(company.settings) })
}

/// The local user needs no approval.
pub fn door(company: Option(Company)) -> people.Door {
  case company {
    Some(company) -> company.door
    None -> people.Everybody(first_administrator: None)
  }
}

const callback_name = "KUMOREN_OIDC_CALLBACK_PATH"

const callback_default = "/auth/callback"

/// What a segment of a path holds without an escape (RFC 3986).
const unreserved =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"

/// Nothing set means one local user. With a part of the settings the hub does not
/// start: it must not fall back to the local user in silence. An empty value
/// counts as not set, because Compose passes those. `KUMOREN_PUBLIC_URL` alone is
/// no part of them: the local user needs it too, to connect accounts.
pub fn read(get: Get) -> Result(Option(Company), Problem) {
  let get = filled(get, _)
  let set =
    [
      scopes_name,
      callback_name,
      admission_name,
      first_administrator_name,
      ..client_names
    ]
    |> list.filter(fn(name) { result.is_ok(get(name)) })
  case get(issuer_name), set {
    Error(Nil), [] -> Ok(None)
    Error(Nil), _ -> Error(Missing(issuer_name))
    Ok(issuer), _ -> {
      use settings <- result.try(settings(get, issuer))
      use door <- result.map(admission(get))
      Some(Company(settings:, door:))
    }
  }
}

fn filled(get: Get, name: String) -> Result(String, Nil) {
  case get(name) {
    Ok("") | Error(Nil) -> Error(Nil)
    Ok(value) -> Ok(value)
  }
}

/// The address of the hub for a browser, without a slash at the end. Only on this
/// computer it may be plain HTTP.
pub fn public_url(get: Get) -> Result(Option(String), Problem) {
  case filled(get, public_url_name) {
    Error(Nil) -> Ok(None)
    Ok(url) -> {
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
      get(name) |> result.replace_error(Missing(name))
    }),
  )
  let scopes =
    get(scopes_name)
    |> result.unwrap("")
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

/// The first administrator is named by their subject at the provider: a name or
/// an address may go to somebody else.
fn admission(get: Get) -> Result(people.Door, Problem) {
  let first_administrator = get(first_administrator_name) |> option.from_result
  // No subject has space around it: it is the end of a line from a file.
  use <- bool.guard(
    option.map(first_administrator, string.trim) != first_administrator,
    Error(Invalid(first_administrator_name)),
  )
  case get(admission_name) {
    Error(Nil) | Ok("everybody") -> Ok(people.Everybody(first_administrator:))
    Ok("approval") -> Ok(people.ApprovedOnly(first_administrator:))
    Ok(_) -> Error(Invalid(admission_name))
  }
}

/// The secrets of the hub with the one of the company, which may not be among
/// `others`: who has one of them must not open the grants.
pub fn secrets(
  company: Option(Company),
  others: List(String),
) -> Result(List(String), Problem) {
  case company {
    None -> Ok(others)
    Some(company) -> {
      let secret = company.settings.grant_secret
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
  let path = get(callback_name) |> result.unwrap(callback_default)
  use segments <- result.try(
    plain_segments(path) |> result.replace_error(Invalid(callback_name)),
  )
  case routes.find(segments) {
    Ok(_) -> Error(Served(callback_name))
    Error(Nil) -> Ok(path)
  }
}

fn plain_segments(path: String) -> Result(List(String), Nil) {
  let path = case string.ends_with(path, "/") {
    True -> string.drop_end(path, 1)
    False -> path
  }
  case string.split(path, "/") {
    ["", first, ..rest] ->
      case list.all([first, ..rest], is_plain) {
        True -> Ok([first, ..rest])
        False -> Error(Nil)
      }
    _ -> Error(Nil)
  }
}

fn is_plain(segment: String) -> Bool {
  segment != ""
  && segment != "."
  && segment != ".."
  && list.all(string.to_graphemes(segment), string.contains(unreserved, _))
}

/// The segments of the path where the provider sends the browser back.
pub fn callback_path(company: Option(Company)) -> List(String) {
  case company {
    Some(company) -> path_of(company.settings.redirect_uri)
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
