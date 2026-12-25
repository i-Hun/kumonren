//// The setting of the launcher of the sandboxes.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company
import hub/launcher_address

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
      use url <- result.try(
        launcher_address.read(url)
        |> result.replace_error(company.Invalid(name)),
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
