//// The settings of sign-in at the provider of a company. `hub/config` reads the
//// environment and calls this with its reader.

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

type Get =
  fn(String) -> Result(String, Nil)

const issuer_name = "KUMOREN_OIDC_ISSUER"

const others = [
  "KUMOREN_OIDC_CLIENT_ID", "KUMOREN_OIDC_CLIENT_SECRET", "KUMOREN_PUBLIC_URL",
]

const scopes_name = "KUMOREN_OIDC_SCOPES"

/// Nothing set means one local user. With a part of the settings the hub does not
/// start: it must not fall back to the local user in silence. An empty value
/// counts as not set, because Compose passes those.
pub fn read(get: Get) -> Result(Option(people.Settings), Problem) {
  let get = fn(name) {
    case get(name) {
      Ok("") | Error(Nil) -> Error(Nil)
      Ok(value) -> Ok(value)
    }
  }
  let set =
    list.filter([scopes_name, ..others], fn(name) { result.is_ok(get(name)) })
  case get(issuer_name), set {
    Error(Nil), [] -> Ok(None)
    Error(Nil), _ -> Error(Missing(issuer_name))
    Ok(issuer), _ -> settings(get, issuer) |> result.map(Some)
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
