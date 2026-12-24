//// The setting of the launcher of the sandboxes.

import gleam/bool
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company

const token_minimum = 32

pub type Launcher {
  Launcher(url: String, token: String)
}

/// Returns its secret too, before the `others`: no later one may repeat it.
pub fn read(
  get: fn(String) -> Result(String, Nil),
  others: List(String),
) -> Result(#(Option(Launcher), List(String)), company.Problem) {
  let name = "KUMOREN_LAUNCHER_URL"
  case get(name) {
    Error(Nil) -> Ok(#(None, others))
    Ok(url) -> {
      let invalid = company.Invalid(name)
      use base <- result.try(request.to(url) |> result.replace_error(invalid))
      use <- bool.guard(
        when: base.host == ""
          || base.query != None
          || string.contains(url, "#")
          || string.ends_with(url, "/"),
        return: Error(invalid),
      )
      let name = "LAUNCHER_TOKEN"
      use secret <- result.try(
        get(name) |> result.replace_error(company.Missing(name)),
      )
      let is_weak =
        string.length(secret) < token_minimum || list.contains(others, secret)
      use <- bool.guard(is_weak, Error(company.Invalid(name)))
      Ok(#(Some(Launcher(url, secret)), [secret, ..others]))
    }
  }
}
