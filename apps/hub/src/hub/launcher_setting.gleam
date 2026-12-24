//// The settings of the launcher of the sandboxes.

import gleam/bool
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// Returns its secret too, before the `others`: no later one may repeat it.
/// `launcher` builds the setting from the URL and the secret.
pub fn read(
  get: fn(String) -> Result(String, Nil),
  others: List(String),
  token token: fn(String) -> Result(String, error),
  invalid invalid: fn(String) -> error,
  launcher launcher: fn(String, String) -> launcher,
) -> Result(#(Option(launcher), List(String)), error) {
  let name = "KUMOREN_LAUNCHER_URL"
  case get(name) {
    Error(Nil) -> Ok(#(None, others))
    Ok(url) -> {
      use base <- result.try(
        request.to(url) |> result.replace_error(invalid(name)),
      )
      use <- bool.guard(
        when: base.host == ""
          || base.query != None
          || string.contains(url, "#")
          || string.ends_with(url, "/"),
        return: Error(invalid(name)),
      )
      use secret <- result.try(token("LAUNCHER_TOKEN"))
      case list.contains(others, secret) {
        True -> Error(invalid("LAUNCHER_TOKEN"))
        False -> Ok(#(Some(launcher(url, secret)), [secret, ..others]))
      }
    }
  }
}
