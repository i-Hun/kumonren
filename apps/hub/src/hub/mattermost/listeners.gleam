//// What brings in the messages of a chat that does not list them itself: the
//// websocket of Slack or the long poll of Telegram. WhatsApp calls the webhook.

import gleam/option.{type Option, None, Some}
import gleam/otp/static_supervisor as supervisor
import hub/mattermost/long_poll
import hub/mattermost/settings.{type Settings}
import hub/mattermost/socket
import pog

pub fn add(
  tree: supervisor.Builder,
  db: pog.Connection,
  chat: Option(Settings),
) -> supervisor.Builder {
  case chat {
    Some(settings.Slack(app_token:, ..)) ->
      supervisor.add(tree, socket.supervised(db, app_token))
    Some(settings.Telegram(token:)) ->
      supervisor.add(tree, long_poll.supervised(db, token))
    Some(settings.Mattermost(..)) | Some(settings.WhatsApp(..)) | None -> tree
  }
}
