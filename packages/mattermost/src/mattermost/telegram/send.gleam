//// Writes to Telegram through the usual Bot API. The result of a shared
//// reply lets later mentions follow its reply chain without a history API.

import gleam/int
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mattermost/push
import mattermost/rest.{type Failure}
import mattermost/telegram/group
import mattermost/telegram/web
import pog

pub fn text(
  database: pog.Connection,
  api: String,
  token: String,
  chat: String,
  message: String,
  buttons: List(#(String, String)),
) -> Result(Nil, Failure) {
  case string.split(chat, ":") {
    [room, topic, parent, root, written] -> {
      use requested_ms <- result.try(
        int.parse(written) |> result.replace_error(rest.UnexpectedAddress),
      )
      web.send_message(
        api,
        token,
        web.Reply(room, topic, parent),
        message,
        buttons,
        Some(fn(sent: web.Sent, text) {
          push.telegram_reply(
            database,
            room,
            topic,
            root,
            requested_ms,
            push.TelegramPost(
              id: int.to_string(sent.id),
              parent:,
              sender: int.to_string(sent.sender),
              author: group.clean(sent.author),
              text: group.clean(text),
              written_ms: sent.date * 1000,
              request: None,
            ),
          )
          |> result.replace_error(rest.Unstored)
        }),
      )
    }
    // Results in flight from before the address carried its root still send.
    [room, topic, parent] ->
      web.send_message(
        api,
        token,
        web.Reply(room, topic, parent),
        message,
        buttons,
        None,
      )
    _ -> web.send_message(api, token, web.Direct(chat), message, buttons, None)
  }
}
