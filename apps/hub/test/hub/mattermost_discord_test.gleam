//// The bot on Discord, against a stand-in: its Gateway, its API and the same
//// rules as on Mattermost.

import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/discord_stand_in.{
  type Stand, Beaten, Called, Close, Connected, Frame, Heard,
}
import hub/mattermost/discord_socket
import hub/mattermost/poller
import hub/mattermost/settings
import hub/mattermost_support.{type Hub}
import hub/send_support
import hub/support
import mattermost
import sessions

const session_id = "session-1"

/// A person with their direct channel, and the hub that listens to the
/// stand-in. `link` is the connection that is open.
type Discord {
  Discord(
    hub: Hub,
    stand: Stand,
    context: Context,
    link: process.Subject(discord_stand_in.Out),
    user: String,
    channel: String,
  )
}

/// Longer than a test, so that no beat is in the way.
const rarely = 600_000

fn with_discord(every_ms: Int, run: fn(Discord) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  use stand <- discord_stand_in.run(every_ms)
  let hosts =
    mattermost.discord_stand_in(
      stand.url <> "/api",
      stand.url <> "/files/",
      "127.0.0.1",
    )
  let api =
    mattermost.discord(hub.database, hosts:, token: discord_stand_in.token)
  let context =
    Context(..hub.context, chats: [
      Mattermost(mattermost.postgres(hub.database, api.surface), api),
    ])
  let assert Ok(listener) =
    discord_socket.start(
      hub.database,
      hosts,
      discord_stand_in.token,
      discord_socket.Waits(
        again_ms: 50,
        longest_ms: 200,
        stable_ms: 0,
        hello_ms: 5000,
      ),
    )
  let link = connected(stand)
  let opening = heard(stand)
  assert string.contains(opening, "\"op\":2")
  // Direct messages and nothing else.
  assert string.contains(opening, "\"intents\":4096")
  let discord =
    Discord(
      hub:,
      stand:,
      context:,
      link:,
      user: snowflake(context),
      channel: snowflake(context),
    )
  dispatch(discord, 1, "READY", [
    #("session_id", json.string(session_id)),
    #(
      "resume_gateway_url",
      json.string(string.replace(stand.url, "http://", "ws://") <> "/link"),
    ),
  ])
  run(discord)
  process.unlink(listener.pid)
  process.send_abnormal_exit(listener.pid, "shutdown")
}

/// An id of now that no other test and no earlier run used.
fn snowflake(context: Context) -> String {
  int.to_string(
    { context.clock.now() * 1000 - 1_420_070_400_000 }
    * 4_194_304
    + int.random(4_000_000),
  )
}

/// The next websocket that the hub opens.
fn connected(stand: Stand) -> process.Subject(discord_stand_in.Out) {
  case process.receive(stand.seen, 5000) {
    Ok(Connected(link)) -> link
    Ok(Called(..)) | Ok(Heard(..)) | Ok(Beaten(..)) -> connected(stand)
    Error(Nil) -> panic as "no websocket"
  }
}

/// The next frame of the hub that is no beat.
fn heard(stand: Stand) -> String {
  case process.receive(stand.seen, 5000) {
    Ok(Heard(text)) -> text
    Ok(Called(..)) | Ok(Connected(..)) | Ok(Beaten(..)) -> heard(stand)
    Error(Nil) -> panic as "no frame"
  }
}

fn dispatch(
  discord: Discord,
  sequence: Int,
  kind: String,
  data: List(#(String, Json)),
) -> Nil {
  json.object([
    #("op", json.int(0)),
    #("s", json.int(sequence)),
    #("t", json.string(kind)),
    #("d", json.object(data)),
  ])
  |> json.to_string
  |> Frame
  |> process.send(discord.link, _)
}

fn written(
  discord: Discord,
  id: String,
  text: String,
  more: List(#(String, Json)),
) -> List(#(String, Json)) {
  [
    #("id", json.string(id)),
    #("channel_id", json.string(discord.channel)),
    #("author", json.object([#("id", json.string(discord.user))])),
    #("content", json.string(text)),
    ..more
  ]
}

/// Delivers an event and waits until the hub has kept it: the beat that is asked
/// for after it comes only then.
fn deliver(discord: Discord, kind: String, data: List(#(String, Json))) -> Nil {
  let sequence = int.random(1_000_000) + 2
  dispatch(discord, sequence, kind, data)
  process.send(discord.link, Frame("{\"op\":1,\"d\":null}"))
  beaten(discord.stand, "\"d\":" <> int.to_string(sequence))
}

fn beaten(stand: Stand, part: String) -> Nil {
  case process.receive(stand.seen, 5000) {
    Ok(Beaten(text)) ->
      case string.contains(text, part) {
        True -> Nil
        False -> beaten(stand, part)
      }
    Ok(Called(..)) | Ok(Connected(..)) | Ok(Heard(..)) -> beaten(stand, part)
    Error(Nil) -> panic as "no beat"
  }
}

fn write(discord: Discord, id: String, text: String) -> Nil {
  deliver(discord, "MESSAGE_CREATE", written(discord, id, text, []))
}

/// The bodies of what the bot posted in this channel since the last look.
fn said(discord: Discord) -> List(String) {
  let path = "/api/channels/" <> discord.channel <> "/messages"
  case process.receive(discord.stand.seen, 0) {
    Ok(Called("POST", at, _, body)) if at == path -> [body, ..said(discord)]
    Ok(Called(..)) | Ok(Connected(..)) | Ok(Heard(..)) | Ok(Beaten(..)) ->
      said(discord)
    Error(Nil) -> []
  }
}

fn pass(discord: Discord) -> List(String) {
  poller.pass(discord.context)
  said(discord)
}

fn linked(discord: Discord) -> String {
  linked_to(discord, support.fresh("person"))
}

fn linked_to(discord: Discord, person: String) -> String {
  let assert Ok(code) = mattermost.issue_code(discord.hub.store, person)
  write(discord, snowflake(discord.context), "link " <> code)
  let assert [reply] = pass(discord)
  assert string.contains(reply, "This account is linked")
  person
}

pub fn nobody_is_answered_before_they_link_test() -> Nil {
  use discord <- with_discord(rarely)
  let id = snowflake(discord.context)
  write(discord, id, "do something")
  let assert [reply] = pass(discord)
  assert string.contains(reply, "not linked")
  assert string.contains(reply, "/app/mattermost")
  // Delivered again, as a resume does: handled once.
  write(discord, id, "do something")
  assert pass(discord) == []
}

pub fn what_is_not_a_direct_message_of_a_person_is_not_read_test() -> Nil {
  use discord <- with_discord(rarely)
  let in_server = [#("guild_id", json.string("5"))]
  let group = [#("channel_type", json.int(3))]
  let pinned = [#("type", json.int(6))]
  let hook = [#("webhook_id", json.string("5"))]
  use more <- list.each([in_server, group, pinned, hook])
  let data = written(discord, snowflake(discord.context), "hello", more)
  deliver(discord, "MESSAGE_CREATE", data)
  assert pass(discord) == []
}

pub fn a_message_of_a_bot_is_not_read_test() -> Nil {
  use discord <- with_discord(rarely)
  let author =
    json.object([
      #("id", json.string(discord.user)),
      #("bot", json.bool(True)),
    ])
  deliver(discord, "MESSAGE_CREATE", [
    #("id", json.string(snowflake(discord.context))),
    #("channel_id", json.string(discord.channel)),
    #("author", author),
    #("content", json.string("hello")),
  ])
  assert pass(discord) == []
}

pub fn a_linked_person_asks_and_gets_the_answer_as_text_test() -> Nil {
  use discord <- with_discord(rarely)
  let person = linked(discord)
  let text = support.fresh("question")
  write(discord, snowflake(discord.context), text)
  assert pass(discord) == []
  mattermost_support.finish(
    discord.hub,
    mattermost_support.claim(discord.hub, text),
  )
  let assert [reply] = pass(discord)
  assert string.contains(reply, "\"content\":\"the answer")
  assert !string.contains(reply, "```\\nthe answer")
  // Nobody is mentioned and no preview of an address is shown.
  assert string.contains(reply, "\"allowed_mentions\":{\"parse\":[]}")
  assert string.contains(reply, "\"flags\":4")
  let assert Ok(_) = discord.context.conversations.find(person, "discord")
  Nil
}

/// The body of the next call of this path.
fn told(discord: Discord, path: String) -> String {
  case process.receive(discord.stand.seen, 5000) {
    Ok(Called("POST", at, _, body)) if at == path -> body
    Ok(Called(..)) | Ok(Connected(..)) | Ok(Heard(..)) | Ok(Beaten(..)) ->
      told(discord, path)
    Error(Nil) -> panic as "no such call"
  }
}

pub fn a_confirmation_is_answered_and_stop_ends_what_runs_test() -> Nil {
  use discord <- with_discord(rarely)
  let approver = company_people.someone(discord.hub.database, "Discord user")
  let person = linked_to(discord, approver.id)
  write(discord, snowflake(discord.context), "stop")
  let assert [nothing] = pass(discord)
  assert string.contains(nothing, "Nothing is running.")
  let text = support.fresh("confirmation")
  write(discord, snowflake(discord.context), text)
  assert pass(discord) == []
  let turn = mattermost_support.claim(discord.hub, text)
  assert send_support.send(discord.context, turn, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(discord.context, turn)
  let assert [card] = pass(discord)
  let assert Ok(#(_, rest)) =
    string.split_once(card, "\"custom_id\":\"approve ")
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  let press = snowflake(discord.context)
  dispatch(discord, 7_000_000, "INTERACTION_CREATE", [
    #("id", json.string(press)),
    #("type", json.int(3)),
    #("token", json.string("press.token")),
    #("channel_id", json.string(discord.channel)),
    #("user", json.object([#("id", json.string(discord.user))])),
    #("data", json.object([#("custom_id", json.string("approve " <> value))])),
  ])
  let path = "/api/interactions/" <> press <> "/press.token/callback"
  assert told(discord, path) == "{\"type\":6}"
  let assert [approved] = pass(discord)
  assert string.contains(approved, "Approved.")
  write(discord, snowflake(discord.context), "stop")
  // The same pass may already bring the end of the stopped turn.
  let assert [stopping, ..] = pass(discord)
  assert string.contains(stopping, "Stopping.")
  let assert Ok(session) = discord.context.conversations.find(person, "discord")
  let assert Ok([entry]) =
    sessions.read_session(discord.context.turns, session_id: session)
  let assert Some(found) = entry.turn
  assert found.state == sessions.Stopping || found.state == sessions.Stopped
}

pub fn a_message_changed_or_deleted_while_it_waits_test() -> Nil {
  use discord <- with_discord(rarely)
  let _ = linked(discord)
  let changed = snowflake(discord.context)
  let deleted = snowflake(discord.context)
  let text = support.fresh("second thought")
  write(discord, changed, "first thought")
  write(discord, deleted, "never")
  deliver(discord, "MESSAGE_UPDATE", written(discord, changed, text, []))
  // A preview that Discord adds names no text.
  deliver(discord, "MESSAGE_UPDATE", [
    #("id", json.string(changed)),
    #("channel_id", json.string(discord.channel)),
  ])
  deliver(discord, "MESSAGE_DELETE", [
    #("id", json.string(deleted)),
    #("channel_id", json.string(discord.channel)),
  ])
  assert pass(discord) == []
  let _ = mattermost_support.claim(discord.hub, text)
  let store = mattermost.postgres(discord.hub.database, mattermost.on_discord)
  let assert Ok(entries) = mattermost.pending(store)
  assert list.count(entries, fn(one) { one.channel_id == discord.channel }) == 1
}

pub fn files_go_both_ways_test() -> Nil {
  use discord <- with_discord(rarely)
  let assert [Mattermost(api:, ..)] = discord.context.chats
  let content = Ok(Some(<<discord_stand_in.file_content:utf8>>))
  assert api.file(discord.channel <> "/1/7") == content
  assert api.file(discord.channel <> "/1/9") == Ok(None)
  assert api.file(discord.channel <> "/404000/7") == Ok(None)
  // An address that is not one of the files of Discord is not asked.
  let assert Error(_) = api.file(discord.channel <> "/1/8")
  let assert Error(_) = api.file("../x/7")
  let assert Ok(held) =
    api.upload(discord.channel, "a \"b\".csv", <<"1;2":utf8>>)
  assert said(discord) == []
  assert api.send(discord.channel, "", [held]) == Ok(Nil)
  let assert [sent] = said(discord)
  assert string.contains(sent, "filename=\"a _b_.csv\"")
  assert string.contains(sent, "1;2")
}

pub fn a_call_that_was_one_too_many_is_made_again_test() -> Nil {
  use discord <- with_discord(rarely)
  let assert [Mattermost(api:, ..)] = discord.context.chats
  assert api.send(discord.channel, "slow down", []) == Ok(Nil)
  let assert [_, _] = said(discord)
  Nil
}

pub fn a_session_is_resumed_after_discord_asks_for_it_test() -> Nil {
  use discord <- with_discord(rarely)
  write(discord, snowflake(discord.context), "before")
  process.send(discord.link, Frame("{\"op\":7,\"d\":null}"))
  let link = connected(discord.stand)
  let resume = heard(discord.stand)
  assert string.contains(resume, "\"op\":6")
  assert string.contains(resume, "\"session_id\":\"" <> session_id <> "\"")
  assert !string.contains(resume, "\"seq\":null")
  let discord = Discord(..discord, link:)
  write(discord, snowflake(discord.context), "after")
  let assert [_, _] = pass(discord)
  Nil
}

pub fn a_new_session_reads_what_was_written_meanwhile_test() -> Nil {
  use discord <- with_discord(rarely)
  let _ = linked(discord)
  let text = support.fresh("meanwhile")
  let message =
    json.object(written(discord, snowflake(discord.context), text, []))
  process.send(
    discord.stand.store,
    discord_stand_in.History(
      discord.channel,
      json.to_string(json.preprocessed_array([message])),
    ),
  )
  process.send(discord.link, Frame("{\"op\":9,\"d\":false}"))
  let link = connected(discord.stand)
  assert string.contains(heard(discord.stand), "\"op\":2")
  let discord = Discord(..discord, link:)
  dispatch(discord, 1, "READY", [
    #("session_id", json.string("session-2")),
    #("resume_gateway_url", json.string("wss://elsewhere.example")),
  ])
  read_history(discord, 200)
  let _ = pass(discord)
  let _ = mattermost_support.claim(discord.hub, text)
  // The token went to no other address: the next session is new.
  process.send(discord.link, Frame("{\"op\":7,\"d\":null}"))
  let _ = connected(discord.stand)
  assert string.contains(heard(discord.stand), "\"op\":2")
}

/// Waits until the hub has asked for the history of the channel, and a little
/// longer, so that it has kept it.
fn read_history(discord: Discord, looks: Int) -> Nil {
  let assert True = looks > 0
  let path = "/api/channels/" <> discord.channel <> "/messages"
  case process.receive(discord.stand.seen, 5000) {
    Ok(Called("GET", at, _, _)) if at == path -> process.sleep(300)
    Ok(Called(..)) | Ok(Connected(..)) | Ok(Heard(..)) | Ok(Beaten(..)) ->
      read_history(discord, looks - 1)
    Error(Nil) -> panic as "no history"
  }
}

pub fn a_connection_whose_beats_get_no_answer_is_replaced_test() -> Nil {
  use discord <- with_discord(100)
  beaten(discord.stand, "\"op\":1")
  process.send(discord.stand.store, discord_stand_in.Mute)
  let _ = connected(discord.stand)
  assert string.contains(heard(discord.stand), "\"op\":6")
}

pub fn a_connection_that_closes_is_replaced_test() -> Nil {
  use discord <- with_discord(rarely)
  process.send(discord.link, Close)
  let _ = connected(discord.stand)
  assert string.contains(heard(discord.stand), "\"op\":6")
}

pub fn a_session_that_cannot_be_resumed_is_given_up_test() -> Nil {
  use discord <- with_discord(rarely)
  // It ran, so it is resumed; then Discord closes every try.
  process.send(discord.link, Close)
  let _ =
    list.fold([1, 2, 3], connected(discord.stand), fn(link, _) {
      assert string.contains(heard(discord.stand), "\"op\":6")
      process.send(link, Close)
      connected(discord.stand)
    })
  assert string.contains(heard(discord.stand), "\"op\":2")
}

pub fn discord_takes_the_place_of_another_chat_test() -> Nil {
  let read = fn(values) {
    settings.read(support.reader(dict.from_list(values)))
  }
  let own = #("KUMONREN_DISCORD_TOKEN", "MTIz.AbC_d.e-f")
  assert read([own]) == Ok([settings.Discord("MTIz.AbC_d.e-f")])
  assert read([#(own.0, "")]) == Ok([])
  // The token goes into a header of every call.
  use wrong <- list.each(["abc", "a.b", "a.b.c d", "a.b.c\r\n", "a..c"])
  assert read([#(own.0, wrong)]) == Error(settings.NotSuchToken(own.0))
}
