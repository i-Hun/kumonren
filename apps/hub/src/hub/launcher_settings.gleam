//// What the hub reads about the launcher of the sandboxes. Pure.

import gleam/bool
import gleam/http/request
import gleam/option.{None}
import gleam/result
import gleam/string
import identity
import sandbox

/// The names of the images and sizes that agents can ask for.
pub type Offered {
  Offered(images: List(String), sizes: List(String))
}

/// What the installation offers when no launcher is set up.
pub fn nothing() -> Offered {
  Offered([], [])
}

/// Checks the URL and reads the lists that the launcher gets too. The error is
/// the name of the variable that is wrong.
pub fn read(
  get: fn(String) -> Result(String, Nil),
  url: String,
) -> Result(Offered, String) {
  let name = "KUMONREN_LAUNCHER_URL"
  use base <- result.try(request.to(url) |> result.replace_error(name))
  use <- bool.guard(
    when: base.host == ""
      || base.query != None
      || string.contains(url, "#")
      || string.ends_with(url, "/"),
    return: Error(name),
  )
  use offered <- result.map(
    sandbox.offered(
      get("SANDBOX_IMAGES") |> result.unwrap(""),
      get("SANDBOX_SIZES") |> result.unwrap(""),
    )
    |> result.map_error(fn(list) { "SANDBOX_" <> string.uppercase(list) }),
  )
  let #(images, sizes) = sandbox.names(offered)
  Offered(images:, sizes:)
}

/// The launcher of the sandboxes, one for each person.
pub type Sandbox {
  /// `name_of` gives the name of the sandbox of a person, `key` the key that
  /// opens the sandbox of this name and no other.
  Sandbox(
    url: String,
    name_of: fn(String) -> String,
    key: fn(String) -> String,
    offered: Offered,
  )
}

/// The sandbox of a person is named after them.
pub fn sandbox(url: String, token: String, offered: Offered) -> Sandbox {
  Sandbox(
    url:,
    name_of: fn(person_id) { person_id },
    key: identity.sandbox_key(secret: token, name: _),
    offered:,
  )
}
