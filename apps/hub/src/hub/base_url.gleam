//// The address of a service that the hub calls: paths are appended to it.

import gleam/http/request.{type Request}
import gleam/option.{None}
import gleam/result
import gleam/string

/// `http` or `https` with a host, without a query, a fragment or a slash at the
/// end.
pub fn check(url: String, or error: error) -> Result(Nil, error) {
  parse(url, or: error) |> result.replace(Nil)
}

/// The checked address for callers that also need to inspect its scheme or host.
pub fn parse(url: String, or error: error) -> Result(Request(String), error) {
  case request.to(url) {
    Ok(base) if base.host != "" && base.query == None ->
      case string.contains(url, "#") || string.ends_with(url, "/") {
        True -> Error(error)
        False -> Ok(base)
      }
    _ -> Error(error)
  }
}
