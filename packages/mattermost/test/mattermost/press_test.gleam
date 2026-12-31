//// A press of a button is the message that the button sends, of the person who
//// pressed it.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mattermost
import mattermost/database
import mattermost/discord/protocol
import mattermost/slack/event
import mattermost/telegram/update
import mattermost/whatsapp/update as whatsapp
import mattermost_press

pub fn telegram_brings_a_press_in_a_private_chat_test() -> Nil {
  let read = fn(kind) {
    let body =
      "{\"result\":[{\"update_id\":1,\"callback_query\":{\"id\":\"77\",\"from\":{\"id\":5,\"is_bot\":false},\"message\":{\"message_id\":3,\"date\":1,\"chat\":{\"id\":9,\"type\":\""
      <> kind
      <> "\"}},\"data\":\"approve a\"}}]}"
    let assert Ok([update.Update(news:, ..)]) = update.read(<<body:utf8>>)
    news
  }
  assert read("private")
    == update.Pressed("77", "9-press-77", "9", "5", "approve a")
  assert read("group") == update.Nothing
}

pub fn slack_brings_a_press_in_a_direct_channel_test() -> Nil {
  let read = fn(channel, thread) {
    let assert Ok(event.Frame(news:, ..)) =
      event.read(
        "{\"type\":\"interactive\",\"envelope_id\":\"e\",\"payload\":{\"type\":\"block_actions\",\"user\":{\"id\":\"U1\"},\"channel\":{\"id\":\""
        <> channel
        <> "\"},\"message\":{\"ts\":\"1.2\""
        <> thread
        <> "},\"actions\":[{\"value\":\"deny a\",\"action_ts\":\"17.5\"}]}}",
      )
    news
  }
  assert read("D1", "")
    == event.Posted("D1-press-17_5", "D1", "U1", "deny a", [])
  let assert event.Posted(channel_id: "D1:1.1", ..) =
    read("D1", ",\"thread_ts\":\"1.1\"")
  assert read("C1", "") == event.Nothing
  // Something else of the app is acknowledged and changes nothing.
  assert event.read(
      "{\"type\":\"interactive\",\"envelope_id\":\"e\",\"payload\":{\"type\":\"shortcut\"}}",
    )
    == Ok(event.Frame(option.Some("e"), event.Nothing))
}

pub fn discord_brings_a_press_in_a_direct_channel_test() -> Nil {
  let read = fn(extra) {
    let assert Ok(protocol.Dispatched(news:, ..)) =
      protocol.read(
        "{\"op\":0,\"s\":1,\"t\":\"INTERACTION_CREATE\",\"d\":{\"id\":\"8\",\"type\":3,\"token\":\"tt\",\"channel_id\":\"4\",\"user\":{\"id\":\"5\"},\"data\":{\"custom_id\":\"approve a\"}"
        <> extra
        <> "}}",
      )
    news
  }
  assert read("") == protocol.Pressed("8", "tt", "4", "5", "approve a")
  assert read(",\"guild_id\":\"1\"") == protocol.Nothing
}

pub fn whatsapp_brings_a_press_test() -> Nil {
  let body =
    "{\"entry\":[{\"changes\":[{\"value\":{\"metadata\":{\"phone_number_id\":\"1\"},\"messages\":[{\"id\":\"wamid\",\"from\":\"4\",\"timestamp\":\"2\",\"type\":\"interactive\",\"interactive\":{\"type\":\"button_reply\",\"button_reply\":{\"id\":\"approve a\",\"title\":\"Approve\"}}}]}}]}]}"
  let assert Ok([whatsapp.Written(account: "4", message: "approve a", ..)]) =
    whatsapp.read(<<body:utf8>>, "1")
  Nil
}

fn press(channel: String, value: String, seal: String) -> BitArray {
  json.object([
    #("user_id", json.string("account")),
    #("channel_id", json.string(channel)),
    #("post_id", json.string("post" <> channel)),
    #(
      "context",
      json.object([
        #("value", json.string(value)),
        #("seal", json.string(seal)),
      ]),
    ),
  ])
  |> json.to_string
  |> fn(body) { <<body:utf8>> }
}

pub fn mattermost_takes_only_a_press_that_the_hub_sealed_test() -> Nil {
  use _, database <- database.with_store
  let channel = string.lowercase(database.fresh())
  let api =
    mattermost_press.with_buttons(
      mattermost.Api(
        surface: mattermost.on_mattermost,
        me: fn() { Ok("bot") },
        channels: fn() { Ok([]) },
        posts: fn(_, _) { Ok([]) },
        send: fn(_, _, _) { Ok(Nil) },
        file: fn(_) { Ok(None) },
        upload: fn(_, _, _) { Error(mattermost.refused(500)) },
      ),
      database,
      "https://chat.example",
      "token",
      "https://hub.example/webhooks/mattermost",
    )
  let value = "approve a"
  let seal = mattermost_press.seal("token", channel, value)
  let take_from = fn(origin, body) {
    mattermost_press.receive(database, "token", origin, body)
  }
  let take = take_from(fn(_, _) { Ok(Some("account")) }, _)
  let not_ours = Error(mattermost_press.NotOurs)
  // The seal is right and the server knows the account as another, or the
  // channel or the post not at all.
  let sealed = press(channel, value, seal)
  assert take_from(fn(_, _) { Ok(Some("another")) }, sealed) == not_ours
  assert take_from(fn(_, _) { Ok(None) }, sealed) == not_ours
  let down = mattermost.refused(500)
  assert take_from(fn(_, _) { Error(down) }, sealed)
    == Error(mattermost_press.Unchecked(down))
  assert take(press(channel, value, "forged")) == not_ours
  assert take(press(channel, "deny a", seal)) == not_ours
  assert take(press(channel <> "x", value, seal)) == not_ours
  assert take(<<"{}":utf8>>) == not_ours
  let mine = fn() {
    let assert Ok(channels) = api.channels()
    list.filter(channels, fn(found) { found.id == channel <> ":press" })
  }
  assert mine() == []
  assert take(press(channel, value, seal)) == Ok(Nil)
  // Pressed twice: one message.
  assert take(press(channel, value, seal)) == Ok(Nil)
  let assert [found] = mine()
  assert mattermost.partner(found.name, bot: "bot") == Ok("account")
  let assert Ok([post]) = api.posts(found.id, 0)
  assert post.message == value && post.user_id == "account"
}

pub fn only_the_other_account_of_a_direct_channel_presses_under_a_post_of_the_bot_test() -> Nil {
  let of = fn(kind, name, by, under) {
    mattermost_press.partner_of(
      <<"{\"id\":\"bot\"}":utf8>>,
      <<
        { "{\"type\":\"" <> kind <> "\",\"name\":\"" <> name <> "\"}" }:utf8,
      >>,
      <<
        { "{\"user_id\":\"" <> by <> "\",\"channel_id\":\"" <> under <> "\"}" }:utf8,
      >>,
      "here",
    )
  }
  assert of("D", "bot__account", "bot", "here") == Some("account")
  assert of("D", "account__bot", "bot", "here") == Some("account")
  assert of("O", "bot__account", "bot", "here") == None
  assert of("D", "one__two", "bot", "here") == None
  assert of("D", "bot__account", "account", "here") == None
  assert of("D", "bot__account", "bot", "elsewhere") == None
}
