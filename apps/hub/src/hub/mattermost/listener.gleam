//// What listens for the chats that deliver what people write. Mattermost is
//// asked by the poller of the bot instead, and WhatsApp calls the webhook.

import gleam/option.{type Option, None, Some}
import gleam/otp/static_supervisor as supervisor
import hub/mattermost/discord_socket
import hub/mattermost/long_poll
import hub/mattermost/settings.{type Settings}
import hub/mattermost/socket
import pog

pub fn add(
  tree: supervisor.Builder,
  chat: Option(Settings),
  db: pog.Connection,
) -> supervisor.Builder {
  case chat {
    Some(settings.Slack(app_token:, ..)) ->
      supervisor.add(tree, socket.supervised(db, app_token))
    Some(settings.Telegram(token:)) ->
      supervisor.add(tree, long_poll.supervised(db, token))
    Some(settings.Discord(token:)) ->
      supervisor.add(tree, discord_socket.supervised(db, token))
    Some(settings.Mattermost(..)) | Some(settings.WhatsApp(..)) | None -> tree
  }
}
