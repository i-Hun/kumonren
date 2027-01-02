//// The `localhost` address at which a browser of this computer opens the hub.
//// An installation on one computer names it beside no public address, so that
//// the sign-ins of connected services have a way back.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub const name = "KUMONREN_LOCAL_URL"

/// The value of the setting is no `http://localhost:PORT`.
pub type NotLocal {
  NotLocal
}

pub fn read(
  get: fn(String) -> Option(String),
) -> Result(Option(String), NotLocal) {
  case get(name) {
    Some("") | None -> Ok(None)
    Some(url) ->
      case is_local(url) {
        True -> Ok(Some(url))
        False -> Error(NotLocal)
      }
  }
}

/// Plain HTTP stays on this computer only at `localhost`.
pub fn is_local(url: String) -> Bool {
  string.starts_with(url, "http://localhost:")
  && result.is_ok(int.parse(string.drop_start(url, 17)))
}
