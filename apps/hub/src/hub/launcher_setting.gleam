//// The settings of the launcher of sandboxes.

import gleam/bool
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company

/// Where the launcher is, and its token.
pub type Launcher {
  Launcher(url: String, token: String)
}

/// The token has at least `minimum` characters. Returns it too, before the
/// `others`: no later secret may repeat it.
pub fn read(
  get: fn(String) -> Option(String),
  others: List(String),
  minimum: Int,
) -> Result(#(Option(Launcher), List(String)), company.Problem) {
  let name = "KUMONREN_LAUNCHER_URL"
  case get(name) {
    None -> Ok(#(None, others))
    Some(url) -> {
      use base <- result.try(
        request.to(url) |> result.replace_error(company.Invalid(name)),
      )
      use <- bool.guard(
        when: base.host == ""
          || base.query != None
          || string.contains(url, "#")
          || string.ends_with(url, "/"),
        return: Error(company.Invalid(name)),
      )
      let name = "LAUNCHER_TOKEN"
      use secret <- result.try(
        get(name) |> option.to_result(company.Missing(name)),
      )
      case string.length(secret) < minimum || list.contains(others, secret) {
        True -> Error(company.Invalid(name))
        False -> Ok(#(Some(Launcher(url, secret)), [secret, ..others]))
      }
    }
  }
}
