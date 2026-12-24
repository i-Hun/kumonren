//// The settings of the launcher of the sandboxes. `hub/config` reads the
//// environment and calls this with its reader.

import gleam/bool
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Problem, Invalid, Missing}

pub type Launcher {
  Launcher(url: String, token: String)
}

const url_name = "KUMOREN_LAUNCHER_URL"

const token_name = "LAUNCHER_TOKEN"

const token_minimum = 32

/// Returns its secret too, before the `others`: no later one may repeat it.
pub fn read(
  get: fn(String) -> Result(String, Nil),
  others: List(String),
) -> Result(#(Option(Launcher), List(String)), Problem) {
  case get(url_name) {
    Error(Nil) -> Ok(#(None, others))
    Ok(url) -> {
      use base <- result.try(
        request.to(url) |> result.replace_error(Invalid(url_name)),
      )
      use <- bool.guard(
        when: base.host == ""
          || base.query != None
          || string.contains(url, "#")
          || string.ends_with(url, "/"),
        return: Error(Invalid(url_name)),
      )
      use token <- result.try(
        get(token_name) |> result.replace_error(Missing(token_name)),
      )
      let short = string.length(token) < token_minimum
      case short || list.contains(others, token) {
        True -> Error(Invalid(token_name))
        False -> Ok(#(Some(Launcher(url:, token:)), [token, ..others]))
      }
    }
  }
}
