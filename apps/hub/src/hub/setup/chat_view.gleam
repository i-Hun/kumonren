//// What `GET /setup` says about the chats. No secret is in it.

import gleam/json
import gleam/list
import gleam/result

/// The chats that are set. `other` is one that only the environment sets.
fn set(text: fn(String) -> String) -> List(#(String, String, String)) {
  let other =
    text("KUMONREN_DISCORD_TOKEN")
    <> text("KUMONREN_TEAMS_APP_ID")
    <> text("KUMONREN_WHATSAPP_TOKEN")
  [
    #(
      "mattermost",
      text("KUMONREN_MATTERMOST_URL"),
      "KUMONREN_MATTERMOST_TOKEN",
    ),
    #("slack", "", "KUMONREN_SLACK_BOT_TOKEN"),
    #("telegram", "", "KUMONREN_TELEGRAM_TOKEN"),
  ]
  |> list.map(fn(chat) { #(chat.0, chat.1, text(chat.2)) })
  |> list.append([#("other", "", other)])
  |> list.filter(fn(chat) { chat.1 <> chat.2 != "" })
}

/// `chat` is for a client of the version with one chat: the first of `chats`.
pub fn fields(text: fn(String) -> String) -> List(#(String, json.Json)) {
  let found = set(text)
  let shown = fn(chat: #(String, String, String)) {
    json.object([
      #("kind", json.string(chat.0)),
      #("url", json.string(chat.1)),
      #("token_set", json.bool(chat.2 != "")),
    ])
  }
  let first = list.first(found) |> result.unwrap(#("none", "", ""))
  [#("chat", shown(first)), #("chats", json.array(found, shown))]
}
