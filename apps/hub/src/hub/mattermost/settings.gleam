//// The settings of the Mattermost bot. `hub/config` reads the environment and
//// calls this with its reader.

import gleam/bool
import gleam/http
import gleam/http/request
import gleam/option.{type Option, None, Some}
import gleam/string

/// The address without a trailing slash, and the token of the bot.
pub type Settings {
  Settings(url: String, token: String)
}

/// `name` is the setting that is wrong or missing.
pub type SettingsError {
  /// The other of the two settings is there.
  NotSet(name: String)
  NotAnAddress(name: String)
}

const url_name = "KUMONREN_MATTERMOST_URL"

const token_name = "KUMONREN_MATTERMOST_TOKEN"

/// Both or none; an empty value counts as not set, because Compose passes
/// those.
pub fn read(
  get: fn(String) -> Option(String),
) -> Result(Option(Settings), SettingsError) {
  let get = fn(name) {
    case get(name) {
      Some("") | None -> None
      Some(value) -> Some(value)
    }
  }
  case get(url_name), get(token_name) {
    None, None -> Ok(None)
    None, Some(_) -> Error(NotSet(url_name))
    Some(_), None -> Error(NotSet(token_name))
    Some(url), Some(token) -> {
      use <- bool.guard(!is_address(url), Error(NotAnAddress(url_name)))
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
