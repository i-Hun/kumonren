//// The settings of the Mattermost bot. `hub/config` reads the environment and
//// calls this with its reader.

import gleam/bool
import gleam/http
import gleam/http/request
import gleam/option.{type Option, None, Some}
import gleam/string

pub type Settings {
  Settings(url: String, token: String)
}

const url_name = "KUMONREN_MATTERMOST_URL"

const token_name = "KUMONREN_MATTERMOST_TOKEN"

/// Both or none; an empty value counts as not set, because Compose passes
/// those. An error names the setting that is wrong or missing.
pub fn read(
  get: fn(String) -> Result(String, Nil),
) -> Result(Option(Settings), String) {
  let get = fn(name) {
    case get(name) {
      Ok("") | Error(Nil) -> None
      Ok(value) -> Some(value)
    }
  }
  case get(url_name), get(token_name) {
    None, None -> Ok(None)
    None, Some(_) -> Error(url_name)
    Some(_), None -> Error(token_name)
    Some(url), Some(token) -> {
      use <- bool.guard(!is_address(url), Error(url_name))
      Ok(Some(Settings(without_slash(url), token)))
    }
  }
}

/// HTTPS only: the token of the bot and private messages would go in the open
/// otherwise.
fn is_address(url: String) -> Bool {
  case request.to(url) {
    Ok(parts) ->
      parts.scheme == http.Https
      && parts.host != ""
      && parts.query == None
      && !string.contains(url, "#")
      && !string.contains(url, "@")
    Error(Nil) -> False
  }
}

fn without_slash(url: String) -> String {
  case string.ends_with(url, "/") {
    True -> without_slash(string.drop_end(url, 1))
    False -> url
  }
}
