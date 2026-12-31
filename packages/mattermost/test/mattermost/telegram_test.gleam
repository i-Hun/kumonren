import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mattermost
import mattermost/database
import mattermost/delivered
import mattermost/surface
import mattermost/telegram/group as shared
import mattermost/telegram/receive
import mattermost/telegram/text.{Entity, Message}
import mattermost/telegram/update
import pog

fn read(message: String) -> update.News {
  let body =
    "{\"ok\":true,\"result\":[{\"update_id\":7,\"message\":" <> message <> "}]}"
  let assert Ok([update.Update(7, news)]) = update.read(<<body:utf8>>)
  news
}

fn private(more: String) -> String {
  "{\"message_id\":3,\"date\":100,\"chat\":{\"id\":5,\"type\":\"private\"},"
  <> "\"from\":{\"id\":5,\"is_bot\":false}"
  <> more
  <> "}"
}

pub fn a_message_of_a_private_chat_is_read_test() -> Nil {
  assert read(private(",\"text\":\"hello\""))
    == update.Posted("5-3", "5", "5", "hello", [], False, 100_000)
  let document =
    ",\"caption\":\"see\",\"document\":{\"file_id\":\"F1\",\"file_name\":\"a.txt\",\"file_size\":3}"
  assert read(private(document))
    == update.Posted(
      "5-3",
      "5",
      "5",
      "see",
      [update.File("F1", "a.txt", 3)],
      False,
      100_000,
    )
  // The largest size of a picture, and one of several parts.
  let photo =
    ",\"media_group_id\":\"9\",\"photo\":[{\"file_id\":\"s\",\"file_size\":1},{\"file_id\":\"l\",\"file_size\":2}]"
  assert read(private(photo))
    == update.Posted(
      "5-g9",
      "5",
      "5",
      "",
      [update.File("l", "photo.jpg", 2)],
      True,
      100_000,
    )
  // A sticker has nothing to read, and the bot says so.
  assert read(private(",\"sticker\":{}"))
    == update.Posted("5-3", "5", "5", "", [], False, 100_000)
}

fn group(more: String) -> String {
  "{\"message_id\":13,\"date\":100,\"chat\":{\"id\":-5,\"type\":\"supergroup\",\"title\":\"Team\"},"
  <> "\"from\":{\"id\":5,\"is_bot\":false,\"first_name\":\"Ada\"}"
  <> more
  <> "}"
}

pub fn human_group_text_is_read_test() -> Nil {
  assert read(group(",\"text\":\"x\""))
    == update.Shared(
      shared.Chat("-5", "Team", True),
      Some(shared.Message(
        "",
        shared.Post("13", "5", "Ada", "x", 100_000),
        [],
        "",
        None,
        False,
      )),
      [],
    )
}

pub fn group_membership_discovers_a_public_chat_test() -> Nil {
  let body =
    "{\"result\":[{\"update_id\":8,\"my_chat_member\":{\"chat\":{\"id\":-5,\"type\":\"supergroup\",\"title\":\"Team\",\"username\":\"team\"},\"new_chat_member\":{\"status\":\"member\"}}}]}"
  assert update.read(<<body:utf8>>)
    == Ok([
      update.Update(
        8,
        update.Shared(shared.Chat("-5", "Team", False), None, []),
      ),
    ])
}

pub fn an_addressed_mention_uses_exact_utf16_span_test() -> Nil {
  let raw = ",\"text\":\"😀 @kumonren ask @kumonren\""
  let entity =
    ",\"entities\":[{\"type\":\"mention\",\"offset\":3,\"length\":9}]"
  let assert update.Shared(_, Some(post), _) = read(group(raw <> entity))
  assert shared.request(post, "kumonren") == Some("😀  ask @kumonren")
  assert shared.request(post, "kumon") == None
  assert shared.request(post, "Kumonren") == None
  let broken = string.replace(entity, "\"offset\":3", "\"offset\":1")
  let assert update.Shared(_, Some(post), _) = read(group(raw <> broken))
  assert shared.request(post, "kumonren") == None
}

pub fn only_an_addressed_stop_command_is_a_group_request_test() -> Nil {
  let raw =
    ",\"text\":\"/stop@kumonren\",\"entities\":[{\"type\":\"bot_command\",\"offset\":0,\"length\":14}]"
  let assert update.Shared(_, Some(post), _) = read(group(raw))
  assert shared.request(post, "kumonren") == Some("stop")
  assert shared.request(post, "anotherbot") == None
  let assert update.Shared(_, Some(post), _) =
    read(group(string.replace(raw, "/stop", "/help")))
  assert shared.request(post, "kumonren") == None
}

pub fn only_an_immediate_reply_from_the_same_topic_is_embedded_test() -> Nil {
  let parent =
    "{\"message_id\":12,\"date\":99,\"chat\":{\"id\":-5},\"is_topic_message\":true,\"message_thread_id\":4,"
    <> "\"from\":{\"id\":9,\"is_bot\":false,\"first_name\":\"Anna\",\"last_name\":\"A\"},\"text\":\"context\",\"reply_to_message\":{\"message_id\":11}}"
  let current =
    ",\"text\":\"reply\",\"is_topic_message\":true,\"message_thread_id\":4,\"reply_to_message\":"
  let assert update.Shared(_, Some(post), _) = read(group(current <> parent))
  assert post.topic == "4"
  assert post.parent == "12"
  assert post.embedded
    == Some(shared.Post("12", "9", "Anna A", "context", 99_000))
  assert shared.request(post, "kumonren") == None
  let cross_topic =
    string.replace(parent, "\"message_thread_id\":4", "\"message_thread_id\":6")
  let cross_room = string.replace(parent, "\"id\":-5", "\"id\":-6")
  use outside <- list.each([cross_topic, cross_room])
  let assert update.Shared(_, Some(post), _) = read(group(current <> outside))
  assert post.parent == "" && post.embedded == None
}

pub fn a_reply_to_a_bot_is_not_a_mention_test() -> Nil {
  let parent =
    "{\"message_id\":12,\"date\":99,\"chat\":{\"id\":-5},\"from\":{\"id\":9,\"is_bot\":true,\"first_name\":\"Bot\"},\"text\":\"prior answer\"}"
  let current =
    ",\"text\":\"reply\",\"message_thread_id\":12,\"reply_to_message\":"
  let assert update.Shared(_, Some(post), _) = read(group(current <> parent))
  assert post.topic == "" && post.parent == "12" && post.embedded == None
  assert shared.request(post, "kumonren") == None
}

pub fn group_system_messages_and_bot_posts_are_discovery_only_test() -> Nil {
  let service = group(",\"pinned_message\":{\"text\":\"@kumonren start\"}")
  let bot = string.replace(group(",\"text\":\"@kumonren\""), "false", "true")
  use found <- list.each([service, bot])
  assert read(found) == update.Shared(shared.Chat("-5", "Team", True), None, [])
}

pub fn a_group_caption_is_read_apart_from_text_test() -> Nil {
  let found =
    group(",\"caption\":\"@kumonren look\",\"voice\":{\"file_id\":\"V\"}")
  let assert update.Shared(_, Some(message), [update.File("V", "voice.ogg", 0)]) =
    read(found)
  assert message.captioned && message.post.text == "@kumonren look"
}

pub fn bots_and_service_messages_are_not_taken_test() -> Nil {
  let bot = string.replace(private(",\"text\":\"x\""), "false", "true")
  let pinned = private(",\"pinned_message\":{}")
  use found <- list.each([bot, pinned, "{\"odd\":1}"])
  assert read(found) == update.Nothing
}

pub fn a_null_character_holds_up_nothing_test() -> Nil {
  let found = read(private(",\"text\":\"a\\u0000b\""))
  assert found == update.Posted("5-3", "5", "5", "ab", [], False, 100_000)
}

fn api(database: pog.Connection) -> mattermost.Api {
  mattermost.telegram(database, api: "http://127.0.0.1:1", token: "1:t")
}

fn waiting(database: pog.Connection, channel: String) -> List(mattermost.Post) {
  let assert Ok(posts) = api(database).posts(channel, 0)
  posts
}

fn part(
  channel: String,
  post: String,
  text: String,
  file: String,
) -> delivered.Kept {
  let files = [delivered.Attached(file, file, 1)]
  delivered.Kept(channel <> "-" <> post, channel, "1", text, files)
}

pub fn parts_become_one_message_that_is_read_when_it_is_whole_test() -> Nil {
  use _store, database <- database.with_store
  let channel = database.fresh()
  let first = part(channel, "g1", "two files", "a")
  let assert Ok(Nil) =
    delivered.keep(database, surface.Telegram, first, settle_ms: 300)
  // What follows waits behind it.
  let after = delivered.Kept(channel <> "-2", channel, "1", "then", [])
  let assert Ok(Nil) =
    delivered.keep(database, surface.Telegram, after, settle_ms: 0)
  let second = part(channel, "g1", "", "b")
  let assert Ok(Nil) =
    delivered.keep(database, surface.Telegram, second, settle_ms: 300)
  // Delivered again.
  let assert Ok(Nil) =
    delivered.keep(database, surface.Telegram, first, settle_ms: 300)
  assert waiting(database, channel) == []
  let assert Ok(channels) = api(database).channels()
  assert !list.any(channels, fn(one) { one.id == channel })
  process.sleep(400)
  let assert [whole, next] = waiting(database, channel)
  assert whole.message == "two files" && next.message == "then"
  assert list.map(whole.files, fn(file) { file.id }) == ["a", "b"]
}

pub fn a_part_of_an_album_is_not_read_at_once_test() -> Nil {
  use _store, database <- database.with_store
  let chat = database.fresh()
  let part = update.Posted(chat <> "-g1", chat, "1", "", [], True, 30)
  let assert Ok(Nil) = receive.keep(database, part, floor_ms: 0)
  assert waiting(database, chat) == []
}

pub fn nothing_written_before_a_restore_is_taken_test() -> Nil {
  use _store, database <- database.with_store
  let chat = database.fresh()
  let written = fn(id, at) {
    update.Posted(chat <> id, chat, "1", "old", [], False, at)
  }
  let assert Ok(Nil) = receive.keep(database, written("-1", 19), floor_ms: 20)
  let assert Ok(Nil) = receive.keep(database, written("-2", 20), floor_ms: 20)
  let assert [only] = waiting(database, chat)
  assert only.id == chat <> "-2"
}

pub fn fences_and_backticks_become_entities_test() -> Nil {
  let block = mattermost.code_block(mattermost.on_telegram, "a<b\n**c**")
  assert text.messages("Asks:\n" <> block <> "\nReply `ok 1` 😀 `x`")
    == [
      Message("Asks:\na<b\n**c**\nReply ok 1 😀 x", [
        Entity("pre", 6, 9),
        Entity("code", 22, 4),
        // The face counts two.
        Entity("code", 30, 1),
      ]),
    ]
  assert text.messages(mattermost.strong(mattermost.on_telegram, "Careful"))
    == [Message("Careful", [Entity("bold", 0, 7)])]
  // A lone backtick is a letter.
  assert text.messages("it`s") == [Message("it`s", [])]
  assert text.messages("```\n \n```") == []
}

pub fn a_long_text_is_cut_as_telegram_counts_it_test() -> Nil {
  let faces = string.repeat("😀", 4000)
  let parts =
    text.messages(mattermost.code_block(mattermost.on_telegram, faces))
  assert list.length(parts) == 3
  list.each(parts, fn(part) {
    assert text.units(part.text) <= 3500
    assert part.entities == [Entity("pre", 0, text.units(part.text))]
  })
  assert string.concat(list.map(parts, fn(part) { part.text })) == faces
}

pub fn a_command_may_have_a_slash_test() -> Nil {
  assert mattermost.command("/stop") == mattermost.Stop
  assert mattermost.command("/link abc") == mattermost.Link("abc")
  // A link to the bot with a code of somebody else must not link by one tap.
  assert mattermost.command("/start abc") == mattermost.Message
  assert mattermost.command("/start") == mattermost.Start
  assert mattermost.command("/approve x1") == mattermost.Approve("x1")
  assert mattermost.command("start abc") == mattermost.Message
  assert mattermost.command("start") == mattermost.Message
}
