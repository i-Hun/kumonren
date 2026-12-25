import gleam/erlang/process
import gleam/list
import gleam/string
import mattermost
import mattermost/database
import mattermost/delivered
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

pub fn groups_bots_and_service_messages_are_not_taken_test() -> Nil {
  let group =
    string.replace(private(",\"text\":\"x\""), "private", "supergroup")
  let bot = string.replace(private(",\"text\":\"x\""), "false", "true")
  let pinned = private(",\"pinned_message\":{}")
  use found <- list.each([group, bot, pinned, "{\"odd\":1}"])
  assert read(found) == update.Nothing
}

pub fn a_null_character_holds_up_nothing_test() -> Nil {
  let found = read(private(",\"text\":\"a\\u0000b\""))
  assert found == update.Posted("5-3", "5", "5", "ab", [], False, 100_000)
}

fn api(db: pog.Connection) -> mattermost.Api {
  mattermost.telegram(db, api: "http://127.0.0.1:1", token: "1:t")
}

fn waiting(db: pog.Connection, channel: String) -> List(mattermost.Post) {
  let assert Ok(posts) = api(db).posts(channel, 0)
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
  use _store, db <- database.with_store
  let channel = database.fresh()
  let first = part(channel, "g1", "two files", "a")
  let assert Ok(Nil) = delivered.keep(db, first, settle_ms: 300)
  // What follows waits behind it.
  let after = delivered.Kept(channel <> "-2", channel, "1", "then", [])
  let assert Ok(Nil) = delivered.keep(db, after, settle_ms: 0)
  let second = part(channel, "g1", "", "b")
  let assert Ok(Nil) = delivered.keep(db, second, settle_ms: 300)
  // Delivered again.
  let assert Ok(Nil) = delivered.keep(db, first, settle_ms: 300)
  assert waiting(db, channel) == []
  let assert Ok(channels) = api(db).channels()
  assert !list.any(channels, fn(one) { one.id == channel })
  process.sleep(400)
  let assert [whole, next] = waiting(db, channel)
  assert whole.message == "two files" && next.message == "then"
  assert list.map(whole.files, fn(file) { file.id }) == ["a", "b"]
}

pub fn a_part_of_an_album_is_not_read_at_once_test() -> Nil {
  use _store, db <- database.with_store
  let chat = database.fresh()
  let part = update.Posted(chat <> "-g1", chat, "1", "", [], True, 30)
  let assert Ok(Nil) = receive.keep(db, part, floor_ms: 0)
  assert waiting(db, chat) == []
}

pub fn nothing_written_before_a_restore_is_taken_test() -> Nil {
  use _store, db <- database.with_store
  let chat = database.fresh()
  let written = fn(id, at) {
    update.Posted(chat <> id, chat, "1", "old", [], False, at)
  }
  let assert Ok(Nil) = receive.keep(db, written("-1", 19), floor_ms: 20)
  let assert Ok(Nil) = receive.keep(db, written("-2", 20), floor_ms: 20)
  let assert [only] = waiting(db, chat)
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
