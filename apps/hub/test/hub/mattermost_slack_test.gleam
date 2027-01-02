//// The bot on Slack, against a stand-in: its websocket, its Web API and the
//// same rules as on Mattermost.

import gleam/dict
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost/settings
import hub/mattermost/socket
import hub/mattermost_support.{type Hub}
import hub/question_support
import hub/send_support
import hub/slack_stand_in.{type Stand, Acknowledged, Called, Connected}
import hub/support
import mattermost
import questions
import sessions

/// A person with their direct channel, and the hub that listens to the stand-in.
type Slack {
  Slack(
    hub: Hub,
    stand: Stand,
    context: Context,
    link: process.Subject(String),
    user: String,
    channel: String,
  )
}

fn with_slack(run: fn(Slack) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  use stand <- slack_stand_in.run
  let api =
    mattermost.slack_at(
      hub.database,
      api: stand.url <> "/api",
      files: stand.url <> "/files/",
      token: slack_stand_in.bot_token,
    )
  let context =
    Context(..hub.context, chats: [
      Mattermost(mattermost.postgres(hub.database, api.surface), api),
    ])
  let open = fn() {
    mattermost.slack_open_at(stand.url <> "/api", slack_stand_in.app_token)
    |> opened
  }
  let assert Ok(listener) =
    socket.start(hub.database, open, max_age_ms: 600_000, again_ms: 100)
  let link = connected(stand)
  run(Slack(
    hub:,
    stand:,
    context:,
    link:,
    user: support.fresh("U"),
    channel: support.fresh("D"),
  ))
  process.unlink(listener.pid)
  process.send_abnormal_exit(listener.pid, "shutdown")
}

fn opened(
  found: Result(String, mattermost.ApiFailure),
) -> Result(String, socket.NotOpened) {
  result.map_error(found, fn(failure) {
    socket.NotOpened(mattermost.api_failure_to_string(failure))
  })
}

/// The next websocket that the hub opens.
fn connected(stand: Stand) -> process.Subject(String) {
  case process.receive(stand.seen, 5000) {
    Ok(Connected(link)) -> link
    Ok(Called(..)) | Ok(Acknowledged(..)) -> connected(stand)
    Error(Nil) -> panic as "no websocket"
  }
}

/// Sends a frame as Slack does and waits for the acknowledgement.
fn deliver(slack: Slack, event: List(#(String, json.Json))) -> Nil {
  frame(slack, "events_api", [#("event", json.object(event))])
}

/// Presses a button that sends this value, below a message of the thread.
fn press(slack: Slack, value: String, thread: String) -> Nil {
  let action = [
    #("type", json.string("button")),
    #("value", json.string(value)),
    #("action_ts", json.string("4.000001")),
  ]
  frame(slack, "interactive", [
    #("type", json.string("block_actions")),
    #("user", json.object([#("id", json.string(slack.user))])),
    #("channel", json.object([#("id", json.string(slack.channel))])),
    #("message", json.object([#("thread_ts", json.string(thread))])),
    #("actions", json.preprocessed_array([json.object(action)])),
  ])
}

fn frame(
  slack: Slack,
  kind: String,
  payload: List(#(String, json.Json)),
) -> Nil {
  let id = support.fresh("envelope")
  json.object([
    #("type", json.string(kind)),
    #("envelope_id", json.string(id)),
    #("payload", json.object(payload)),
  ])
  |> json.to_string
  |> process.send(slack.link, _)
  acknowledged(slack, id)
}

fn acknowledged(slack: Slack, id: String) -> Nil {
  case process.receive(slack.stand.seen, 5000) {
    Ok(Acknowledged(text)) -> {
      assert text == "{\"envelope_id\":\"" <> id <> "\"}"
      Nil
    }
    Ok(Called(..)) | Ok(Connected(..)) -> acknowledged(slack, id)
    Error(Nil) -> panic as "no acknowledgement"
  }
}

fn write(
  slack: Slack,
  ts: String,
  text: String,
  thread: Option(String),
) -> Nil {
  let thread = case thread {
    Some(thread) -> [#("thread_ts", json.string(thread))]
    None -> []
  }
  deliver(slack, [
    #("type", json.string("message")),
    #("channel_type", json.string("im")),
    #("channel", json.string(slack.channel)),
    #("user", json.string(slack.user)),
    #("ts", json.string(ts)),
    #("text", json.string(text)),
    ..thread
  ])
}

/// The bodies of what the bot posted in this channel since the last look.
fn said(slack: Slack) -> List(String) {
  case process.receive(slack.stand.seen, 0) {
    Ok(Called(path, _, body)) -> {
      let posted =
        path == "/api/chat.postMessage" && string.contains(body, slack.channel)
      case posted {
        True -> [body, ..said(slack)]
        False -> said(slack)
      }
    }
    Ok(Connected(..)) | Ok(Acknowledged(..)) -> said(slack)
    Error(Nil) -> []
  }
}

fn pass(slack: Slack) -> List(String) {
  poller.pass(slack.context)
  said(slack)
}

fn linked(slack: Slack) -> String {
  linked_to(slack, support.fresh("person"))
}

fn linked_to(slack: Slack, person: String) -> String {
  let assert Ok(code) = mattermost.issue_code(slack.hub.store, person)
  write(slack, "1.000001", "link " <> code, None)
  let assert [reply] = pass(slack)
  assert string.contains(reply, "This account is linked")
  person
}

pub fn nobody_is_answered_before_they_link_test() -> Nil {
  use slack <- with_slack
  write(slack, "1.000001", "do something", None)
  let assert [reply] = pass(slack)
  assert string.contains(reply, "not linked")
  assert string.contains(reply, "/app/mattermost")
  // Slack sends it again: it is handled once.
  write(slack, "1.000001", "do something", None)
  assert pass(slack) == []
}

pub fn a_question_in_a_thread_is_answered_in_the_thread_test() -> Nil {
  use slack <- with_slack
  let person = linked(slack)
  let text = support.fresh("question")
  write(slack, "2.000001", text, Some("1.500000"))
  assert pass(slack) == []
  let turn = mattermost_support.claim(slack.hub, text)
  let answer =
    "Ask @here, <!channel>, <@U123> & <#C123>.\n"
    <> "<https://example.test/?a=1&b=2|masked> [docs](https://docs.example.test/)"
  let assert Ok(_) =
    sessions.complete_turn(
      slack.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: json.object([#("text", json.string(answer))]) |> json.to_string,
      private_draft: "keep `this` <@U123>",
    )
  let assert [reply] = pass(slack)
  assert support.text_of(reply, "channel") == slack.channel
  assert support.text_of(reply, "thread_ts") == "1.500000"
  assert support.text_of(reply, "text")
    == "Ask @here, &lt;!channel&gt;, &lt;@U123&gt; &amp; &lt;#C123&gt;.\n"
    <> "&lt;https://example.test/?a=1&amp;b=2|masked&gt; [docs](https://docs.example.test/)\n"
    <> "Private draft:\n```\nkeep `this` &lt;@U123&gt;\n```"
  assert string.contains(reply, "\"unfurl_links\":false")
  assert string.contains(reply, "\"unfurl_media\":false")
  assert !string.contains(reply, "\"link_names\"")
  // The conversation is named after Slack.
  let assert Ok(_) = slack.context.conversations.find(person, "slack")
  Nil
}

pub fn stop_ends_what_runs_test() -> Nil {
  use slack <- with_slack
  let person = linked(slack)
  write(slack, "2.000001", "Stop", None)
  let assert [nothing] = pass(slack)
  assert string.contains(nothing, "Nothing is running.")
  let text = support.fresh("long")
  write(slack, "3.000001", text, None)
  assert pass(slack) == []
  let turn = mattermost_support.claim(slack.hub, text)
  write(slack, "4.000001", "stop", None)
  let assert [reply] = pass(slack)
  assert string.contains(reply, "Stopping.")
  let assert Ok(session) = slack.context.conversations.find(person, "slack")
  let assert Ok([entry]) =
    sessions.read_session(slack.context.turns, session_id: session)
  let assert Some(found) = entry.turn
  assert found.turn_id == turn.id && found.state == sessions.Stopping
}

pub fn a_confirmation_in_a_thread_is_answered_from_the_channel_test() -> Nil {
  use slack <- with_slack
  let approver = company_people.someone(slack.hub.database, "Slack user")
  let _ = linked_to(slack, approver.id)
  let text = support.fresh("confirmation")
  write(slack, "2.000001", text, Some("1.500000"))
  assert pass(slack) == []
  let turn = mattermost_support.claim(slack.hub, text)
  assert send_support.send(slack.context, turn, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(slack.context, turn)
  let assert [card] = pass(slack)
  assert string.contains(card, "\"thread_ts\":\"1.500000\"")
  let assert Ok(#(_, rest)) = string.split_once(card, "`approve ")
  let assert Ok(#(code, _)) = string.split_once(rest, "`")
  write(slack, "3.000001", "approve " <> code, None)
  let assert [reply] = pass(slack)
  assert string.contains(reply, "Approved.")
  // The button is pressed later than the code was written.
  let assert Ok(#(_, rest)) = string.split_once(card, "\"value\":\"deny ")
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  press(slack, "deny " <> value, "1.500000")
  let assert [reply] = pass(slack)
  assert string.contains(reply, "already answered")
  assert string.contains(reply, "\"thread_ts\":\"1.500000\"")
}

pub fn the_agent_writes_first_after_a_yes_test() -> Nil {
  use slack <- with_slack
  let approver = company_people.someone(slack.hub.database, "Slack user")
  let _ = linked_to(slack, approver.id)
  let hub = mattermost_support.Hub(..slack.hub, context: slack.context)
  let text = support.fresh("first")
  write(slack, "2.000001", text, None)
  assert pass(slack) == []
  let turn = mattermost_support.claim(hub, text)
  let arguments = [
    #("call_id", json.string("c1")),
    #("tool", json.string("chat_message")),
    #("arguments", json.string("{\"text\":\"the build is green\"}")),
  ]
  let call = fn(turn: support.Turn) {
    support.call(slack.context, turn, turn.token, "send", "send", arguments)
  }
  assert call(turn) == send_support.waiting
  let assert #(200, _) = send_support.wait(slack.context, turn)
  let assert [card] = pass(slack)
  let assert Ok(#(_, rest)) = string.split_once(card, "`approve ")
  let assert Ok(#(code, _)) = string.split_once(rest, "`")
  write(slack, "3.000001", "approve " <> code, None)
  let assert [_] = pass(slack)
  let next = mattermost_support.claim(hub, text)
  assert send_support.content(call(next)) == "sent to the chat of your person"
  let assert [sent] = said(slack)
  assert string.contains(sent, "```\\nthe build is green\\n```")
}

pub fn a_number_in_the_channel_answers_a_question_of_a_thread_test() -> Nil {
  use slack <- with_slack
  let _ = linked(slack)
  let text = support.fresh("choice")
  write(slack, "2.000001", text, Some("1.500000"))
  assert pass(slack) == []
  let #(key, body) = support.claim_until(slack.context, text, 1000)
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key: key,
    )
  question_support.waits(slack.context, turn, question_support.arguments)
  let assert [_] = pass(slack)
  let assert Ok(Some(question)) = questions.open(slack.hub.database, turn.id)
  write(slack, "3.000001", "2", None)
  let assert [reply] = pass(slack)
  assert string.contains(reply, "Answered")
  let assert Ok(Some(found)) = questions.find(slack.hub.database, question.id)
  assert found.state == questions.Answered("December")
}

pub fn a_message_deleted_while_it_waits_never_starts_test() -> Nil {
  use slack <- with_slack
  write(slack, "5.000001", "never", None)
  deliver(slack, [
    #("type", json.string("message")),
    #("channel_type", json.string("im")),
    #("subtype", json.string("message_deleted")),
    #("channel", json.string(slack.channel)),
    #("deleted_ts", json.string("5.000001")),
  ])
  assert pass(slack) == []
}

pub fn a_new_websocket_follows_one_that_slack_closes_test() -> Nil {
  use slack <- with_slack
  process.send(
    slack.link,
    "{\"type\":\"disconnect\",\"reason\":\"refresh_requested\"}",
  )
  let slack = Slack(..slack, link: connected(slack.stand))
  write(slack, "6.000001", "after", None)
  let assert [_] = pass(slack)
  Nil
}

pub fn files_go_both_ways_test() -> Nil {
  use slack <- with_slack
  let assert [Mattermost(api:, ..)] = slack.context.chats
  assert api.file("F1") == Ok(Some(<<slack_stand_in.file_content:utf8>>))
  assert api.file("gone") == Ok(None)
  // The token goes to no other address.
  let assert Error(_) = api.file("elsewhere")
  assert api.upload(slack.channel, "a.csv", <<"1;2":utf8>>)
    == Ok(mattermost.Stored("F9"))
  assert api.send(slack.channel <> ":1.5", "<!channel>", [
      mattermost.Stored("F9"),
    ])
    == Ok(Nil)
  let calls = called(slack)
  let assert Ok(uploaded) =
    list.find(calls, fn(call) { call.0 == "/files/upload" })
  assert uploaded.1 == "1;2"
  let assert Ok(shared) =
    list.find(calls, fn(call) { call.0 == "/api/files.completeUploadExternal" })
  assert string.contains(shared.1, "\"thread_ts\":\"1.5\"")
  assert string.contains(shared.1, "&lt;!channel&gt;")
  assert string.contains(shared.1, "\"id\":\"F9\"")
}

fn called(slack: Slack) -> List(#(String, String)) {
  case process.receive(slack.stand.seen, 0) {
    Ok(Called(path, _, body)) -> [#(path, body), ..called(slack)]
    Ok(Connected(..)) | Ok(Acknowledged(..)) -> called(slack)
    Error(Nil) -> []
  }
}

pub fn slack_takes_the_place_of_mattermost_test() -> Nil {
  let read = fn(values) {
    settings.read(support.reader(dict.from_list(values)))
  }
  let app = #("KUMONREN_SLACK_APP_TOKEN", "xapp-1")
  let bot = #("KUMONREN_SLACK_BOT_TOKEN", "xoxb-1")
  assert read([app, bot]) == Ok([settings.Slack("xapp-1", "xoxb-1")])
  assert read([app]) == Error(settings.NotSet("KUMONREN_SLACK_BOT_TOKEN"))
  assert read([bot]) == Error(settings.NotSet("KUMONREN_SLACK_APP_TOKEN"))
  assert read([#(app.0, bot.1), #(bot.0, app.1)])
    == Error(settings.NotSuchToken("KUMONREN_SLACK_APP_TOKEN"))
  assert read([app, #(bot.0, "xoxp-1")])
    == Error(settings.NotSuchToken("KUMONREN_SLACK_BOT_TOKEN"))
  assert read([
      app,
      bot,
      #("KUMONREN_MATTERMOST_URL", "https://chat.example"),
      #("KUMONREN_MATTERMOST_TOKEN", "t"),
    ])
    == Ok([
      settings.Mattermost("https://chat.example", "t", None),
      settings.Slack("xapp-1", "xoxb-1"),
    ])
}
