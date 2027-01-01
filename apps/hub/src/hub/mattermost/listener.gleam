//// What listens for the chats that deliver what people write over a connection
//// of the hub. Mattermost is asked by the poller of the bot. Teams and WhatsApp
//// call webhooks of the hub.

import gleam/list
import gleam/otp/static_supervisor as supervisor
import hub/mattermost/discord_socket
import hub/mattermost/long_poll
import hub/mattermost/settings.{type Settings}
import hub/mattermost/socket
import pog

pub fn add(
  tree: supervisor.Builder,
  chats: List(Settings),
  database: pog.Connection,
) -> supervisor.Builder {
  use tree, chat <- list.fold(chats, tree)
  case chat {
    settings.Slack(app_token:, ..) ->
      supervisor.add(tree, socket.supervised(database, app_token))
    settings.Telegram(token:) ->
      supervisor.add(tree, long_poll.supervised(database, token))
    settings.Discord(token:) ->
      supervisor.add(tree, discord_socket.supervised(database, token))
    // Mattermost is asked, and Teams and WhatsApp call the hub.
    settings.Mattermost(..) | settings.Teams(..) | settings.WhatsApp(..) -> tree
  }
}
