//// The settings of the chat bot, of Mattermost, Slack, Telegram or WhatsApp.
//// `hub/config` reads the environment and calls this with its reader.

import gleam/bool
import gleam/http
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// One chat for an installation.
pub type Settings {
  /// The address without a trailing slash, and the token of the bot.
  Mattermost(url: String, token: String)
  /// The token of the app, which opens the websocket, and that of the bot.
  Slack(app_token: String, bot_token: String)
  /// The token that BotFather gave the bot.
  Telegram(token: String)
  /// The access token of the number of the bot, what its webhook checks, and the
  /// name and language of an approved template.
  WhatsApp(token: String, webhook: Webhook, template: Option(#(String, String)))
}

/// What a call of the webhook of WhatsApp is checked with.
pub type Webhook {
  Webhook(phone_id: String, app_secret: String, verify_token: String)
}

/// `name` is the setting that is wrong or missing.
pub type SettingsError {
  /// The other of the two settings is there.
  NotSet(name: String)
  NotAnAddress(name: String)
  /// A token of another kind: the two of Slack look alike.
  NotSuchToken(name: String)
  /// A second chat is set beside the first.
  SecondChat(name: String)
}

const url_name = "KUMONREN_MATTERMOST_URL"

const token_name = "KUMONREN_MATTERMOST_TOKEN"

const app_token_name = "KUMONREN_SLACK_APP_TOKEN"

const bot_token_name = "KUMONREN_SLACK_BOT_TOKEN"

const telegram_name = "KUMONREN_TELEGRAM_TOKEN"

const whatsapp_token_name = "KUMONREN_WHATSAPP_TOKEN"

const phone_name = "KUMONREN_WHATSAPP_PHONE_ID"

const secret_name = "KUMONREN_WHATSAPP_APP_SECRET"

const verify_name = "KUMONREN_WHATSAPP_VERIFY_TOKEN"

const template_name = "KUMONREN_WHATSAPP_TEMPLATE"

/// All settings of one chat or none; an empty value counts as not set, because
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
  use telegram <- result.try(read_telegram(get(telegram_name)))
  use whatsapp <- result.try(read_whatsapp(get))
  let found =
    [
      #(mattermost, url_name),
      #(slack, app_token_name),
      #(telegram, telegram_name),
      #(whatsapp, whatsapp_token_name),
    ]
    |> list.filter_map(fn(chat) {
      case chat.0 {
        Some(settings) -> Ok(#(settings, chat.1))
        None -> Error(Nil)
      }
    })
  case found {
    [] -> Ok(None)
    [#(settings, _)] -> Ok(Some(settings))
    [_, #(_, second), ..] -> Error(SecondChat(second))
  }
}

/// The four that the bot needs, all or none, and a template as `name:language`.
fn read_whatsapp(
  get: fn(String) -> Option(String),
) -> Result(Option(Settings), SettingsError) {
  let names = [whatsapp_token_name, phone_name, secret_name, verify_name]
  use <- bool.guard(
    list.all([template_name, ..names], fn(name) { get(name) == None }),
    Ok(None),
  )
  let need = fn(name) { option.to_result(get(name), NotSet(name)) }
  use token <- result.try(need(whatsapp_token_name))
  use phone_id <- result.try(need(phone_name))
  use app_secret <- result.try(need(secret_name))
  use verify_token <- result.try(need(verify_name))
  // It goes into the address of every call.
  use <- bool.guard(
    !made_of(phone_id, "0123456789"),
    Error(NotSuchToken(phone_name)),
  )
  use <- bool.guard(
    !made_of(token, token_letters),
    Error(NotSuchToken(whatsapp_token_name)),
  )
  use template <- result.map(case get(template_name) {
    None -> Ok(None)
    Some(template) ->
      case string.split(template, ":") {
        [name, language] if name != "" && language != "" ->
          Ok(Some(#(name, language)))
        _ -> Error(NotSuchToken(template_name))
      }
  })
  let webhook = Webhook(phone_id:, app_secret:, verify_token:)
  Some(WhatsApp(token:, webhook:, template:))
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

/// The number of the bot, `:` and letters. It goes into the address of every
/// call.
fn read_telegram(
  token: Option(String),
) -> Result(Option(Settings), SettingsError) {
  case token {
    None -> Ok(None)
    Some(token) ->
      case string.split(token, ":") {
        [number, secret] ->
          case made_of(number, "0123456789") && made_of(secret, token_letters) {
            True -> Ok(Some(Telegram(token)))
            False -> Error(NotSuchToken(telegram_name))
          }
        _ -> Error(NotSuchToken(telegram_name))
      }
  }
}

const token_letters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"

fn made_of(text: String, letters: String) -> Bool {
  text != "" && list.all(string.to_graphemes(text), string.contains(letters, _))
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
