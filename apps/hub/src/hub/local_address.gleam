//// The `localhost` address at which a browser of this computer opens the hub.
//// Without a public address, sign-ins for connected services come back here.

import gleam/int
import gleam/option.{type Option, None, Some}

pub const name = "KUMONREN_LOCAL_URL"

/// The setting is not `http://localhost:PORT` with a decimal port in 1..65535.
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

fn is_local(url: String) -> Bool {
  case url {
    // The integer parser accepts a leading plus, but the port is digits only.
    "http://localhost:+" <> _ -> False
    "http://localhost:" <> port ->
      case int.parse(port) {
        Ok(port) -> port >= 1 && port <= 65_535
        Error(_) -> False
      }
    _ -> False
  }
}
