//// What listens for the chats that deliver what people write over a connection
//// of the hub. Mattermost is asked by the poller of the bot. Teams and WhatsApp
//// call webhooks of the hub.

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
  database: pog.Connection,
) -> supervisor.Builder {
  case chat {
    Some(settings.Slack(app_token:, ..)) ->
      supervisor.add(tree, socket.supervised(database, app_token))
    Some(settings.Telegram(token:)) ->
      supervisor.add(tree, long_poll.supervised(database, token))
    Some(settings.Discord(token:)) ->
      supervisor.add(tree, discord_socket.supervised(database, token))
    // Mattermost is asked, and Teams and WhatsApp call the hub.
    Some(settings.Mattermost(..))
    | Some(settings.Teams(..))
    | Some(settings.WhatsApp(..))
    | None -> tree
  }
}
