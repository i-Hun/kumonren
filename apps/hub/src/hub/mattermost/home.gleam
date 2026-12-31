//// The chats of a person. Each chat has its own link, so a person may have
//// several; what nobody asked for just now goes to the one where they wrote
//// last.

import gleam/int
import gleam/list
import gleam/option.{type Option}
import gleam/result
import hub/context.{type Context, type Mattermost}
import mattermost

/// The bot of a chat, and the account and direct channel of the person there.
pub type Home {
  Home(bot: Mattermost, account: String, channel: String)
}

/// The chat where they wrote last is the first.
pub fn all(
  context: Context,
  person: String,
) -> Result(List(Home), mattermost.Failure) {
  linked(context.chats, person)
}

fn linked(
  chats: List(Mattermost),
  person: String,
) -> Result(List(Home), mattermost.Failure) {
  use found <- result.map(
    list.try_map(chats, fn(bot) {
      use chat <- result.map(mattermost.chat_of(bot.store, person))
      option.map(chat, fn(chat) { #(chat.2, Home(bot, chat.0, chat.1)) })
    }),
  )
  option.values(found)
  |> list.sort(fn(a, b) { int.compare(b.0, a.0) })
  |> list.map(fn(one) { one.1 })
}

/// `None` for a person without a linked chat.
pub fn of(
  context: Context,
  person: String,
) -> Result(Option(Home), mattermost.Failure) {
  among(context.chats, person)
}

/// As `of`, among these chats.
pub fn among(
  chats: List(Mattermost),
  person: String,
) -> Result(Option(Home), mattermost.Failure) {
  use found <- result.map(linked(chats, person))
  list.first(found) |> option.from_result
}
