//// The bot of the chat that the settings name.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/mattermost/log
import hub/mattermost/recipient
import hub/mattermost/settings.{type Settings, type Webhook}
import hub/mattermost/teams_bot
import mattermost
import mattermost_rooms
import people
import pog

/// The calls of the bot on this chat.
pub fn api(database: pog.Connection, chat: Settings) -> mattermost.Api {
  case chat {
    settings.Mattermost(url:, token:) -> mattermost.http(url, token)
    settings.Slack(bot_token:, ..) -> mattermost.slack(database, bot_token)
    settings.Telegram(token:) ->
      mattermost.telegram(database, api: mattermost.telegram_api, token:)
    settings.Discord(token:) ->
      mattermost.discord(database, hosts: mattermost.discord_hosts, token:)
    settings.Teams(app_id:, password:, tenant:) ->
      teams_bot.api(database, app_id, password, tenant)
    settings.WhatsApp(token:, webhook:, templates:) ->
      mattermost.whatsapp(
        database,
        mattermost.whatsapp_of_meta(
          token,
          webhook.phone_id,
          notices(database, templates),
        ),
      )
  }
}

/// WhatsApp allows only approved templates after 24 hours. Resolve the link
/// only when a notice has actually been claimed, and only for a choice.
pub fn notices(
  database: pog.Connection,
  templates: List(#(String, String)),
) -> Option(fn(String) -> #(String, String)) {
  let store = mattermost.postgres(database)
  template(templates, fn(account) {
    case
      mattermost.person_of(store, account)
      |> log.failed("the link of an account")
    {
      Ok(Some(id)) -> recipient.of(database, id).language
      Ok(None) | Error(_) -> people.English
    }
  })
}

/// Keep the exact approved locale (e.g. en_US). A single configured template
/// remains the fallback for an installation without an English one.
pub fn template(
  templates: List(#(String, String)),
  language: fn(String) -> people.Language,
) -> Option(fn(String) -> #(String, String)) {
  case templates {
    [] -> None
    [first, ..] -> {
      let preferred = fn(code, fallback) {
        list.find(templates, fn(pair) {
          pair.1 == code || string.starts_with(pair.1, code <> "_")
        })
        |> result.unwrap(fallback)
      }
      let english = preferred("en", first)
      let russian = preferred("ru", english)
      case english == russian {
        True -> Some(fn(_) { english })
        False ->
          Some(fn(account) {
            case language(account) {
              people.English -> english
              people.Russian -> russian
            }
          })
      }
    }
  }
}

/// The shared channels of the chat, if the hub can read them.
pub fn rooms(chat: Settings) -> Option(mattermost_rooms.Rooms) {
  case chat {
    settings.Mattermost(url:, token:) ->
      Some(mattermost_rooms.mattermost(url, token))
    settings.Slack(..)
    | settings.Telegram(..)
    | settings.Discord(..)
    | settings.Teams(..)
    | settings.WhatsApp(..) -> None
  }
}

/// The shared chats of the bot that receives Slack or Telegram events.
pub fn pushed_rooms(chat: Settings) -> Option(mattermost_rooms.Push) {
  case chat {
    settings.Slack(bot_token:, ..) ->
      Some(mattermost_rooms.Slack(mattermost_rooms.slack_api, bot_token))
    settings.Telegram(..) -> Some(mattermost_rooms.Telegram)
    settings.Mattermost(..)
    | settings.Discord(..)
    | settings.Teams(..)
    | settings.WhatsApp(..) -> None
  }
}

/// What a chat that calls the hub checks its calls with.
pub fn webhook(chat: Option(Settings)) -> Option(Webhook) {
  case chat {
    Some(settings.WhatsApp(webhook:, ..)) -> Some(webhook)
    Some(settings.Mattermost(..))
    | Some(settings.Slack(..))
    | Some(settings.Telegram(..))
    | Some(settings.Discord(..))
    | Some(settings.Teams(..))
    | None -> None
  }
}
