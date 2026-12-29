//// The settings of the launcher of sandboxes.

import gleam/bool
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company
import offers

/// The names of the images and sizes that agents can ask for.
pub type Offered {
  Offered(images: List(String), sizes: List(String))
}

/// What the installation offers when no launcher is set up.
pub fn nothing() -> Offered {
  Offered([], [])
}

/// Where the launcher is, its token, and what it offers.
pub type Launcher {
  Launcher(url: String, token: String, offered: Offered)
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
      use offered <- result.try(offered(get))
      let name = "LAUNCHER_TOKEN"
      use secret <- result.try(
        get(name) |> option.to_result(company.Missing(name)),
      )
      case string.length(secret) < minimum || list.contains(others, secret) {
        True -> Error(company.Invalid(name))
        False -> Ok(#(Some(Launcher(url, secret, offered)), [secret, ..others]))
      }
    }
  }
}

/// The hub reads the lists that the launcher gets too.
fn offered(
  get: fn(String) -> Option(String),
) -> Result(Offered, company.Problem) {
  use catalog <- result.map(
    offers.read(
      get("SANDBOX_IMAGES") |> option.unwrap(""),
      get("SANDBOX_SIZES") |> option.unwrap(""),
    )
    |> result.map_error(fn(bad) { company.Invalid(offers.variable(bad)) }),
  )
  let #(images, sizes) = offers.names(catalog)
  Offered(images:, sizes:)
}
