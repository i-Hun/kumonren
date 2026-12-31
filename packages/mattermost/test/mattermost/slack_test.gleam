import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mattermost
import mattermost/database
import mattermost/slack/event
import mattermost/slack/rooms
import mattermost/slack/text
import pog

fn frame(event: String) -> String {
  "{\"type\":\"events_api\",\"envelope_id\":\"e1\",\"payload\":{\"event\":"
  <> event
  <> "}}"
}

fn message(channel: String, ts: String, more: String) -> String {
  frame(
    "{\"type\":\"message\",\"channel_type\":\"im\",\"channel\":\""
    <> channel
    <> "\",\"user\":\"U1\",\"ts\":\""
    <> ts
    <> "\",\"text\":\"hello\""
    <> more
    <> "}",
  )
}

fn news(found: String) -> event.News {
  let assert Ok(event.Frame(ack: Some("e1"), news:)) = event.read(found)
  news
}

/// The api of Slack over this database. It calls nobody: only what was
/// delivered is read.
fn api(database: pog.Connection) -> mattermost.Api {
  mattermost.slack_at(
    database,
    api: "http://127.0.0.1:1",
    files: "x:",
    token: "t",
  )
}

fn waiting(api: mattermost.Api, channel: String) -> List(mattermost.Post) {
  let assert Ok(posts) = api.posts(channel, 0)
  posts
}

pub fn a_message_of_a_person_is_read_test() -> Nil {
  let found = news(message("D1", "17.000100", ""))
  assert found == event.Posted("D1-17_000100", "D1", "U1", "hello", [])
  let in_thread = news(message("D1", "18.1", ",\"thread_ts\":\"17.000100\""))
  assert in_thread == event.Posted("D1-18_1", "D1:17.000100", "U1", "hello", [])
  let with_file =
    news(message(
      "D1",
      "19.1",
      ",\"subtype\":\"file_share\",\"files\":[{\"id\":\"F1\",\"name\":\"a.txt\",\"size\":3}]",
    ))
  let assert event.Posted(files: [file], ..) = with_file
  assert file == event.Attached("F1", "a.txt", 3)
}

fn shared(place: String, extra: String) -> String {
  frame(
    "{\"type\":\"message\",\"channel_type\":\""
    <> place
    <> "\",\"channel\":\"C1\",\"user\":\"U1\",\"ts\":\"17.012345\",\"text\":\"<@U9> a &amp; b\""
    <> extra
    <> "}",
  )
}

pub fn shared_posts_keep_native_text_and_exact_thread_identity_test() -> Nil {
  assert news(shared("channel", ""))
    == event.Shared(
      "C1",
      "17.012345",
      "C1-17_012345",
      "U1",
      "<@U9> a &amp; b",
      17_012,
      [],
    )
  assert news(shared("group", ",\"subtype\":\"file_share\""))
    == event.Shared(
      "C1",
      "17.012345",
      "C1-17_012345",
      "U1",
      "<@U9> a &amp; b",
      17_012,
      [],
    )
  assert news(shared(
      "channel",
      ",\"subtype\":\"thread_broadcast\",\"thread_ts\":\"10.000100\"",
    ))
    == event.Shared(
      "C1",
      "10.000100",
      "C1-17_012345",
      "U1",
      "<@U9> a &amp; b",
      17_012,
      [],
    )
  assert rooms.latest("C1-17_012345") == "17.012345"
  assert rooms.latest("C1-17_000100") == "17.000100"
}

pub fn bots_edits_and_system_messages_are_not_shared_test() -> Nil {
  let of_a_bot = message("D1", "1.1", ",\"bot_id\":\"B1\"")
  let joined = message("D1", "1.2", ",\"subtype\":\"channel_join\"")
  let reaction = frame("{\"type\":\"reaction_added\"}")
  let app_mention =
    frame(
      "{\"type\":\"app_mention\",\"channel_type\":\"channel\",\"channel\":\"C1\",\"user\":\"U1\",\"ts\":\"17.012345\",\"text\":\"<@U9> a &amp; b\"}",
    )
  use found <- list.each([
    of_a_bot,
    joined,
    reaction,
    app_mention,
    shared("channel", ",\"bot_id\":\"B1\""),
    shared("channel", ",\"bot_profile\":{\"id\":\"B1\"}"),
    shared("channel", ",\"subtype\":\"channel_join\""),
    shared("channel", ",\"subtype\":\"message_changed\""),
    shared("group", ",\"subtype\":\"message_deleted\""),
    shared("mpim", ""),
  ])
  assert news(found) == event.Nothing
}

pub fn an_exact_native_bot_mention_starts_a_request_test() -> Nil {
  assert rooms.request(" <@U9> a &amp; <#C9|general> <@U9> ", "U9")
    == Some("a & #general")
  assert rooms.request("<@U9>", "U9") == Some("")
  assert rooms.request("<@U90> @U9 &lt;@U9&gt; <@U9|bot>", "U9") == None
}

pub fn a_change_a_deletion_and_the_end_are_read_test() -> Nil {
  let changed =
    "{\"type\":\"message\",\"channel_type\":\"im\",\"subtype\":\"message_changed\",\"channel\":\"D1\",\"message\":{\"ts\":\"1.1\",\"text\":\"new\"}}"
  assert news(frame(changed)) == event.Edited("D1-1_1", "new")
  // Deleted, but it has replies.
  let buried =
    string.replace(changed, "\"text\":\"new\"", "\"subtype\":\"tombstone\"")
  assert news(frame(buried)) == event.Deleted("D1-1_1")
  let deleted =
    "{\"type\":\"message\",\"channel_type\":\"im\",\"subtype\":\"message_deleted\",\"channel\":\"D1\",\"deleted_ts\":\"1.1\"}"
  assert news(frame(deleted)) == event.Deleted("D1-1_1")
  let assert Ok(event.Frame(ack: None, news: event.Closing)) =
    event.read("{\"type\":\"disconnect\",\"reason\":\"refresh_requested\"}")
  let assert Ok(event.Frame(ack: None, news: event.Nothing)) =
    event.read("{\"type\":\"hello\"}")
  Nil
}

pub fn a_message_waits_until_it_is_handled_test() -> Nil {
  use _, database <- database.with_store
  let store = mattermost.postgres(database, mattermost.on_slack)
  let api = api(database)
  let channel = "D" <> database.fresh()
  let id = channel <> "-1_1"
  let found = message(channel, "1.1", "")
  let ack = Some("{\"envelope_id\":\"e1\"}")
  let assert Ok(heard) = mattermost.slack_receive(database, found)
  assert heard.reply == ack && !heard.closing
  // Slack sends it again.
  let assert Ok(_) = mattermost.slack_receive(database, found)
  let assert [post] = waiting(api, channel)
  assert post.id == id && post.message == "hello" && post.user_id == "U1"
  let assert Ok(channels) = api.channels()
  let assert Ok(listed) = list.find(channels, fn(one) { one.id == channel })
  assert listed.name == "U1__slack" && listed.last_post_at == post.create_at

  assert mattermost.handled(store, id, channel, "U1") == Ok(Nil)
  assert waiting(api, channel) == []
  // A late repeat of a handled message is not kept.
  let assert Ok(_) = mattermost.slack_receive(database, found)
  assert waiting(api, channel) == []
}

pub fn a_message_delivered_late_is_after_what_was_read_test() -> Nil {
  use _, database <- database.with_store
  let store = mattermost.postgres(database, mattermost.on_slack)
  let channel = "D" <> database.fresh()
  let far = 9_000_000_000_000
  let assert Ok(Nil) = mattermost.move_cursor(store, channel, far)
  let assert Ok(_) =
    mattermost.slack_receive(database, message(channel, "1.1", ""))
  let assert [first] = waiting(api(database), channel)
  assert first.create_at == far + 1
  let assert Ok(_) =
    mattermost.slack_receive(database, message(channel, "1.2", ""))
  let assert [_, second] = waiting(api(database), channel)
  assert second.create_at == far + 2
}

pub fn links_and_signs_of_slack_become_plain_text_test() -> Nil {
  let cases = [
    #("a &lt;b&gt; &amp;amp; c", "a <b> &amp; c"),
    #("<http://kumonren.example|kumonren.example>", "kumonren.example"),
    #("<https://a.example/x?q=1&amp;r=2>", "https://a.example/x?q=1&r=2"),
    #("<https://a.example|the page>", "the page (https://a.example)"),
    #("<mailto:a@b.example|a@b.example>", "a@b.example"),
    #("<@U9> and <#C9|general> <!here>", "@U9 and #general @here"),
    #("2 < 3", "2 < 3"),
  ]
  use #(delivered, written) <- list.each(cases)
  assert text.plain(delivered) == written
}

pub fn a_long_text_is_cut_without_breaking_its_code_block_test() -> Nil {
  let line = string.repeat("a", 100)
  let inside = list.repeat(line, 80) |> string.join("\n")
  let block = mattermost.code_block(mattermost.on_slack, inside)
  let parts = text.parts("Title\n" <> block <> "\nend")
  assert list.length(parts) == 3
  list.each(parts, fn(part) {
    assert string.length(part) <= 3500
    // Every block that opens in a part closes in it.
    assert { list.length(string.split(part, "```")) - 1 } % 2 == 0
  })
  let kept =
    parts
    |> string.join("\n")
    |> string.replace("\n```\n```\n", "\n")
  assert kept == "Title\n" <> block <> "\nend"
  assert text.parts("short") == ["short"]
  // One line that is longer than a message.
  let long = text.parts(string.repeat("b", 8000))
  assert string.join(long, "") == string.repeat("b", 8000)
}

pub fn no_three_backticks_stand_together_in_a_block_of_slack_test() -> Nil {
  let block = mattermost.code_block(mattermost.on_slack, "x ````` y")
  let assert [_, inside, _] = string.split(block, "```")
  assert !string.contains(inside, "``")
  assert mattermost.code_block(mattermost.on_slack, "a `b`")
    == "```\na `b`\n```"
}

pub fn stop_is_a_command_of_one_word_test() -> Nil {
  assert mattermost.command(" Stop ") == mattermost.Stop
  assert mattermost.command("stop the job") == mattermost.Message
  assert mattermost.direct("D1:17.1") == "D1"
  assert mattermost.direct("D1") == "D1"
}

pub fn only_the_readable_files_of_the_sender_are_kept_test() -> Nil {
  let files =
    ",\"files\":[{\"name\":\"no id\",\"user\":\"U1\"},"
    <> "{\"id\":\"F1\",\"name\":\"mine\",\"size\":1,\"user\":\"U1\"},"
    <> "{\"id\":\"F2\",\"name\":\"theirs\",\"size\":1,\"user\":\"U2\"},"
    <> "{\"id\":\"F3\",\"name\":\"nobody\",\"size\":1}]"
  let assert event.Shared(files: kept, ..) = news(shared("channel", files))
  assert kept == [event.Attached("F1", "mine", 1)]
}
