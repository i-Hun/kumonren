//// The address of the launcher as the setting gives it.

import gleam/http/request
import gleam/option.{None}
import gleam/string

/// Paths are added to its end, so it has a host and ends without a query, a
/// fragment and a slash.
pub fn read(url: String) -> Result(String, Nil) {
  case request.to(url) {
    Ok(base) if base.host != "" && base.query == None ->
      case string.contains(url, "#") || string.ends_with(url, "/") {
        True -> Error(Nil)
        False -> Ok(url)
      }
    Ok(_) | Error(Nil) -> Error(Nil)
  }
}
