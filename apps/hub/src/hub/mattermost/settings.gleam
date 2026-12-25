//// The settings of the chat bot, of Mattermost or of Slack. `hub/config` reads
//// the environment and calls this with its reader.

import gleam/bool
import gleam/http
import gleam/http/request
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// One chat for an installation.
pub type Settings {
  /// The address without a trailing slash, and the token of the bot.
  Mattermost(url: String, token: String)
  /// The token of the app, which opens the websocket, and that of the bot.
  Slack(app_token: String, bot_token: String)
}

/// `name` is the setting that is wrong or missing.
pub type SettingsError {
  /// The other of the two settings is there.
  NotSet(name: String)
  NotAnAddress(name: String)
  /// A token of another kind: the two of Slack look alike.
  NotSuchToken(name: String)
  /// Slack is set beside Mattermost.
  SecondChat(name: String)
}

const url_name = "KUMONREN_MATTERMOST_URL"

const token_name = "KUMONREN_MATTERMOST_TOKEN"

const app_token_name = "KUMONREN_SLACK_APP_TOKEN"

const bot_token_name = "KUMONREN_SLACK_BOT_TOKEN"

/// Both settings of one chat or none; an empty value counts as not set, because
/// Compose passes those.
pub fn read(
  get: fn(String) -> Option(String),
) -> Result(Option(Settings), SettingsError) {
  let get = fn(name) {
    case get(name) {
      Some("") | None -> None
      Some(value) -> Some(value)
    }
  }
  use mattermost <- result.try(read_mattermost(get(url_name), get(token_name)))
  use slack <- result.try(read_slack(get(app_token_name), get(bot_token_name)))
  case mattermost, slack {
    Some(_), Some(_) -> Error(SecondChat(app_token_name))
    Some(_), None -> Ok(mattermost)
    None, _ -> Ok(slack)
  }
}

fn read_mattermost(
  url: Option(String),
  token: Option(String),
) -> Result(Option(Settings), SettingsError) {
  case url, token {
    None, None -> Ok(None)
    None, Some(_) -> Error(NotSet(url_name))
    Some(_), None -> Error(NotSet(token_name))
    Some(url), Some(token) -> {
      use <- bool.guard(!is_address(url), Error(NotAnAddress(url_name)))
      Ok(Some(Mattermost(without_slash(url), token)))
    }
  }
}

fn read_slack(
  app_token: Option(String),
  bot_token: Option(String),
) -> Result(Option(Settings), SettingsError) {
  case app_token, bot_token {
    None, None -> Ok(None)
    None, Some(_) -> Error(NotSet(app_token_name))
    Some(_), None -> Error(NotSet(bot_token_name))
    Some("xapp-" <> _ as app_token), Some("xoxb-" <> _ as bot_token) ->
      Ok(Some(Slack(app_token:, bot_token:)))
    Some("xapp-" <> _), Some(_) -> Error(NotSuchToken(bot_token_name))
    Some(_), Some(_) -> Error(NotSuchToken(app_token_name))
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
