//// The settings of the chat bot, of Mattermost, Slack, Telegram, Discord,
//// Microsoft Teams or WhatsApp. `hub/config` reads the environment and calls
//// this with its reader.

import gleam/bool
import gleam/http
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mattermost

/// One chat. An installation may have one of each kind.
pub type Settings {
  /// The address without a trailing slash, the token of the bot and where the
  /// server posts the press of a button: without that address no buttons.
  Mattermost(url: String, token: String, presses: Option(String))
  /// The token of the app, which opens the websocket, and that of the bot.
  Slack(app_token: String, bot_token: String)
  /// The token that BotFather gave the bot.
  Telegram(token: String)
  /// The token of the bot of a Discord application.
  Discord(token: String)
  /// The application registered for the bot of Teams: its id, a secret of it
  /// and the id of the tenant of the company.
  Teams(app_id: String, password: String, tenant: String)
  /// The access token of the number of the bot, what its webhook checks, and the
  /// names and languages of approved templates.
  WhatsApp(token: String, webhook: Webhook, templates: List(#(String, String)))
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
}

const url_name = "KUMONREN_MATTERMOST_URL"

const token_name = "KUMONREN_MATTERMOST_TOKEN"

/// The address of the hub, which company sign-in needs too.
const public_name = "KUMONREN_PUBLIC_URL"

/// After it, where Mattermost posts the press of a button.
const presses_path = "/webhooks/mattermost"

const app_token_name = "KUMONREN_SLACK_APP_TOKEN"

const bot_token_name = "KUMONREN_SLACK_BOT_TOKEN"

const telegram_name = "KUMONREN_TELEGRAM_TOKEN"

const discord_name = "KUMONREN_DISCORD_TOKEN"

const teams_app_name = "KUMONREN_TEAMS_APP_ID"

const teams_password_name = "KUMONREN_TEAMS_APP_PASSWORD"

const teams_tenant_name = "KUMONREN_TEAMS_TENANT_ID"

const whatsapp_token_name = "KUMONREN_WHATSAPP_TOKEN"

const phone_name = "KUMONREN_WHATSAPP_PHONE_ID"

const secret_name = "KUMONREN_WHATSAPP_APP_SECRET"

const verify_name = "KUMONREN_WHATSAPP_VERIFY_TOKEN"

const template_name = "KUMONREN_WHATSAPP_TEMPLATE"

/// The chats that have a token here, whole or not.
pub fn named(get: fn(String) -> Option(String)) -> List(mattermost.Surface) {
  [
    #(mattermost.on_mattermost, token_name),
    #(mattermost.on_slack, bot_token_name),
    #(mattermost.on_telegram, telegram_name),
    #(mattermost.on_discord, discord_name),
    #(mattermost.on_teams, teams_app_name),
    #(mattermost.on_whatsapp, whatsapp_token_name),
  ]
  |> list.filter_map(fn(chat) {
    case get(chat.1) {
      Some("") | None -> Error(Nil)
      Some(_) -> Ok(chat.0)
    }
  })
}

/// All settings of a chat or none of them; an empty value counts as not set, because
/// Compose passes those.
pub fn read(
  get: fn(String) -> Option(String),
) -> Result(List(Settings), SettingsError) {
  let get = fn(name) {
    case get(name) {
      Some("") | None -> None
      Some(value) -> Some(value)
    }
  }
  use mattermost <- result.try(read_mattermost(
    get(url_name),
    get(token_name),
    get(public_name),
  ))
  use slack <- result.try(read_slack(get(app_token_name), get(bot_token_name)))
  use telegram <- result.try(read_telegram(get(telegram_name)))
  use discord <- result.try(read_discord(get(discord_name)))
  use teams <- result.try(read_teams(
    get(teams_app_name),
    get(teams_password_name),
    get(teams_tenant_name),
  ))
  use whatsapp <- result.map(read_whatsapp(get))
  option.values([mattermost, slack, telegram, discord, teams, whatsapp])
}

/// The four that the bot needs, all or none, and approved `name:language` pairs.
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
  use templates <- result.map(case get(template_name) {
    None -> Ok([])
    Some(value) ->
      list.try_map(string.split(value, ","), fn(pair) {
        case string.split(string.trim(pair), ":") {
          [name, language] if name != "" && language != "" ->
            Ok(#(name, language))
          _ -> Error(NotSuchToken(template_name))
        }
      })
  })
  let webhook = Webhook(phone_id:, app_secret:, verify_token:)
  Some(WhatsApp(token:, webhook:, templates:))
}

fn read_mattermost(
  url: Option(String),
  token: Option(String),
  public: Option(String),
) -> Result(Option(Settings), SettingsError) {
  case url, token {
    None, None -> Ok(None)
    None, Some(_) -> Error(NotSet(url_name))
    Some(_), None -> Error(NotSet(token_name))
    Some(url), Some(token) -> {
      use <- bool.guard(!is_address(url), Error(NotAnAddress(url_name)))
      let presses =
        option.map(public, fn(hub) { without_slash(hub) <> presses_path })
      Ok(Some(Mattermost(without_slash(url), token, presses)))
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

/// Three words with dots between them. It goes into a header of every call.
fn read_discord(
  token: Option(String),
) -> Result(Option(Settings), SettingsError) {
  case token {
    None -> Ok(None)
    Some(token) -> {
      let parts = string.split(token, ".")
      let usual =
        list.length(parts) == 3 && list.all(parts, made_of(_, token_letters))
      case usual {
        True -> Ok(Some(Discord(token)))
        False -> Error(NotSuchToken(discord_name))
      }
    }
  }
}

/// All three or none. The two ids go into addresses and are compared with
/// what Teams sends, which writes them in small letters.
fn read_teams(
  app_id: Option(String),
  password: Option(String),
  tenant: Option(String),
) -> Result(Option(Settings), SettingsError) {
  case app_id, password, tenant {
    None, None, None -> Ok(None)
    None, _, _ -> Error(NotSet(teams_app_name))
    _, None, _ -> Error(NotSet(teams_password_name))
    _, _, None -> Error(NotSet(teams_tenant_name))
    Some(app_id), Some(password), Some(tenant) -> {
      let app_id = string.lowercase(app_id)
      let tenant = string.lowercase(tenant)
      let is_id = made_of(_, "0123456789abcdef-")
      case is_id(app_id), is_id(tenant) {
        True, True -> Ok(Some(Teams(app_id:, password:, tenant:)))
        False, _ -> Error(NotSuchToken(teams_app_name))
        True, False -> Error(NotSuchToken(teams_tenant_name))
      }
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
