//// The bot of the chat that the settings name.

import gleam/option.{type Option, None, Some}
import hub/mattermost/settings.{type Settings, type Webhook}
import mattermost
import pog

/// The calls of the bot on this chat.
pub fn api(db: pog.Connection, chat: Settings) -> mattermost.Api {
  case chat {
    settings.Mattermost(url:, token:) -> mattermost.http(url, token)
    settings.Slack(bot_token:, ..) -> mattermost.slack(db, bot_token)
    settings.Telegram(token:) ->
      mattermost.telegram(db, api: mattermost.telegram_api, token:)
    settings.Discord(token:) ->
      mattermost.discord(db, hosts: mattermost.discord_hosts, token:)
    settings.WhatsApp(token:, webhook:, template:) ->
      mattermost.whatsapp(
        db,
        api: mattermost.whatsapp_api,
        files: mattermost.whatsapp_files,
        token:,
        phone_id: webhook.phone_id,
        template:,
      )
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
    | None -> None
  }
}
