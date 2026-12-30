//// The bots of the chats that the settings name.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/mattermost/log
import hub/mattermost/recipient
import hub/mattermost/settings.{type Settings, type Webhook}
import hub/mattermost/teams_bot
import mattermost
import mattermost_press
import mattermost_rooms
import people
import pog

/// The calls of the bot on this chat.
pub fn api(database: pog.Connection, chat: Settings) -> mattermost.Api {
  case chat {
    settings.Mattermost(url:, token:, presses:) -> {
      let bot = mattermost.http(url, token)
      case presses {
        None -> bot
        Some(address) ->
          mattermost_press.with_buttons(bot, database, url, token, address)
      }
    }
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
  let store = mattermost.postgres(database, mattermost.on_whatsapp)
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

/// The shared channels of the chat that the hub can read.
pub fn rooms(chats: List(Settings)) -> Option(mattermost_rooms.Rooms) {
  use chat <- first(chats)
  case chat {
    settings.Mattermost(url:, token:, ..) ->
      Some(mattermost_rooms.mattermost(url, token))
    settings.Slack(..)
    | settings.Telegram(..)
    | settings.Discord(..)
    | settings.Teams(..)
    | settings.WhatsApp(..) -> None
  }
}

/// The shared chats of the bots that receive Slack or Telegram events.
pub fn pushed_rooms(chats: List(Settings)) -> List(mattermost_rooms.Push) {
  use chat <- list.filter_map(chats)
  case chat {
    settings.Slack(bot_token:, ..) ->
      Ok(mattermost_rooms.Slack(mattermost_rooms.slack_api, bot_token))
    settings.Telegram(..) -> Ok(mattermost_rooms.Telegram)
    settings.Mattermost(..)
    | settings.Discord(..)
    | settings.Teams(..)
    | settings.WhatsApp(..) -> Error(Nil)
  }
}

/// What the calls of WhatsApp are checked with.
pub fn webhook(chats: List(Settings)) -> Option(Webhook) {
  use chat <- first(chats)
  case chat {
    settings.WhatsApp(webhook:, ..) -> Some(webhook)
    settings.Mattermost(..)
    | settings.Slack(..)
    | settings.Telegram(..)
    | settings.Discord(..)
    | settings.Teams(..) -> None
  }
}

/// Takes the presses of buttons that the server of Mattermost posts.
pub type Presses =
  fn(BitArray) -> Result(Nil, mattermost_press.NotTaken)

/// `None` while Mattermost has no address of the hub.
pub fn presses(
  database: pog.Connection,
  chats: List(Settings),
) -> Option(Presses) {
  use chat <- first(chats)
  case chat {
    settings.Mattermost(url:, token:, presses: Some(_)) -> {
      let origin = mattermost_press.origin(url, token)
      Some(mattermost_press.receive(database, token, origin, _))
    }
    settings.Mattermost(presses: None, ..)
    | settings.Slack(..)
    | settings.Telegram(..)
    | settings.Discord(..)
    | settings.Teams(..)
    | settings.WhatsApp(..) -> None
  }
}

fn first(chats: List(Settings), of: fn(Settings) -> Option(a)) -> Option(a) {
  list.find_map(chats, fn(chat) { option.to_result(of(chat), Nil) })
  |> option.from_result
}
