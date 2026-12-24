//// The settings of sign-in at the provider of a company and of who may enter.
//// `hub/config` reads the environment and calls this with its reader.

import gleam/bool
import gleam/http
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import people

pub type Problem {
  Missing(name: String)
  Invalid(name: String)
}

pub type Company {
  Company(settings: people.Settings, door: people.Door)
}

type Get =
  fn(String) -> Result(String, Nil)

const issuer_name = "KUMOREN_OIDC_ISSUER"

const others = [
  "KUMOREN_OIDC_CLIENT_ID", "KUMOREN_OIDC_CLIENT_SECRET", "KUMOREN_PUBLIC_URL",
]

const scopes_name = "KUMOREN_OIDC_SCOPES"

const admission_name = "KUMOREN_ADMISSION"

const first_administrator_name = "KUMOREN_FIRST_ADMINISTRATOR"

/// The local user needs no approval.
pub fn door(company: Option(Company)) -> people.Door {
  case company {
    Some(company) -> company.door
    None -> people.Everybody(first_administrator: None)
  }
}

/// Nothing set means one local user. With a part of the settings the hub does not
/// start: it must not fall back to the local user in silence. An empty value
/// counts as not set, because Compose passes those.
pub fn read(get: Get) -> Result(Option(Company), Problem) {
  let get = fn(name) {
    case get(name) {
      Ok("") | Error(Nil) -> Error(Nil)
      Ok(value) -> Ok(value)
    }
  }
  let set =
    [scopes_name, admission_name, first_administrator_name, ..others]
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

fn settings(get: Get, issuer: String) -> Result(people.Settings, Problem) {
  use <- bool.guard(!is_address(issuer), Error(Invalid(issuer_name)))
  use values <- result.try(
    list.try_map(others, fn(name) {
      get(name) |> result.replace_error(Missing(name))
    }),
  )
  let scopes =
    get(scopes_name)
    |> result.unwrap("")
    |> string.split(" ")
    |> list.filter(fn(scope) { scope != "" })
  case values {
    [client_id, client_secret, public_url] -> {
      use <- bool.guard(
        !is_address(public_url) || path_of(public_url) != "",
        Error(Invalid("KUMOREN_PUBLIC_URL")),
      )
      Ok(people.Settings(
        issuer:,
        client_id:,
        client_secret:,
        redirect_uri: public_url <> "/auth/callback",
        scopes:,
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
