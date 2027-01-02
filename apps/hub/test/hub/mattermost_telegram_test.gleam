//// The bot on Telegram, against a stand-in of its Bot API: the long poll, the
//// messages and files of the bot and the same rules as on Mattermost.

import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/long_poll
import hub/mattermost/poller
import hub/mattermost/settings
import hub/mattermost_support.{type Hub}
import hub/send_support
import hub/support
import hub/telegram_stand_in.{type Stand, Called, Written}
import mattermost
import sessions

/// A person with their private chat, and the hub that asks the stand-in.
type Telegram {
  Telegram(hub: Hub, stand: Stand, context: Context, chat: Int)
}

fn with_telegram(run: fn(Telegram) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  use stand <- telegram_stand_in.run
  let api =
    mattermost.telegram(
      hub.database,
      api: stand.url,
      token: telegram_stand_in.token,
    )
  let context =
    Context(..hub.context, chats: [
      Mattermost(mattermost.postgres(hub.database, api.surface), api),
    ])
  run(Telegram(hub:, stand:, context:, chat: unique()))
}

/// A number that no other test and no earlier run used.
fn unique() -> Int {
  let assert Ok(number) =
    support.fresh("n")
    |> string.to_graphemes
    |> list.filter(fn(letter) { string.contains("0123456789", letter) })
    |> string.concat
    |> string.slice(0, 15)
    |> int.parse
  number
}

fn message(
  telegram: Telegram,
  kind: String,
  number: Int,
  fields: List(#(String, Json)),
) -> #(Int, Json) {
  let id = unique()
  let now = telegram.context.clock.now()
  let update =
    json.object([
      #("update_id", json.int(id)),
      #(
        kind,
        json.object([
          #("message_id", json.int(number)),
          #("date", json.int(now)),
          #(
            "chat",
            json.object([
              #("id", json.int(telegram.chat)),
              #("type", json.string("private")),
            ]),
          ),
          #(
            "from",
            json.object([
              #("id", json.int(telegram.chat)),
              #("is_bot", json.bool(False)),
            ]),
          ),
          ..fields
        ]),
      ),
    ])
  #(id, update)
}

/// Lets the hub ask for what was written, and gives the offset for the next.
fn poll(telegram: Telegram, offset: Int) -> Int {
  let assert Ok(next) =
    mattermost.telegram_poll(
      telegram.hub.database,
      telegram.stand.url,
      telegram_stand_in.token,
      offset,
      0,
    )
  next
}

fn deliver(telegram: Telegram, update: #(Int, Json)) -> Nil {
  process.send(telegram.stand.updates, Written(update.0, update.1))
  let _ = poll(telegram, update.0)
  Nil
}

fn write(telegram: Telegram, number: Int, text: String) -> Nil {
  deliver(
    telegram,
    message(telegram, "message", number, [#("text", json.string(text))]),
  )
}

/// Presses a button that sends this value.
fn press(telegram: Telegram, value: String) -> Nil {
  let id = unique()
  let account = #("id", json.int(telegram.chat))
  let query = [
    #("id", json.string("77")),
    #("from", json.object([account])),
    #(
      "message",
      json.object([
        #("chat", json.object([account, #("type", json.string("private"))])),
      ]),
    ),
    #("data", json.string(value)),
  ]
  process.send(
    telegram.stand.updates,
    Written(
      id,
      json.object([
        #("update_id", json.int(id)),
        #("callback_query", json.object(query)),
      ]),
    ),
  )
  let assert Ok(Called("getUpdates", asked)) = {
    let _ = drained(telegram)
    let _ = poll(telegram, id)
    process.receive(telegram.stand.seen, 0)
  }
  assert string.contains(asked, "callback_query")
}

fn drained(telegram: Telegram) -> List(String) {
  called(telegram, "")
}

/// The bodies of what the bot posted in this chat since the last look.
fn said(telegram: Telegram) -> List(String) {
  called(telegram, "sendMessage")
}

fn called(telegram: Telegram, method: String) -> List(String) {
  case process.receive(telegram.stand.seen, 0) {
    Ok(Called(found, body)) -> {
      let mine = string.contains(body, int.to_string(telegram.chat))
      case found == method && mine {
        True -> [body, ..called(telegram, method)]
        False -> called(telegram, method)
      }
    }
    Error(Nil) -> []
  }
}

fn pass(telegram: Telegram) -> List(String) {
  poller.pass(telegram.context)
  said(telegram)
}

fn linked(telegram: Telegram) -> String {
  linked_to(telegram, support.fresh("person"))
}

fn linked_to(telegram: Telegram, person: String) -> String {
  let assert Ok(code) = mattermost.issue_code(telegram.hub.store, person)
  write(telegram, 1, "/link " <> code)
  let assert [reply] = pass(telegram)
  assert string.contains(reply, "This account is linked")
  person
}

pub fn nobody_is_answered_before_they_link_test() -> Nil {
  use telegram <- with_telegram
  let update =
    message(telegram, "message", 1, [#("text", json.string("/start"))])
  deliver(telegram, update)
  let assert [reply] = pass(telegram)
  assert string.contains(reply, "not linked")
  // The address of the page; the code to send is marked as code.
  assert string.contains(reply, "/app/mattermost")
  assert string.contains(reply, "\"type\":\"code\"")
  // Delivered again: handled once.
  let _ = poll(telegram, 0)
  assert pass(telegram) == []
}

pub fn a_linked_person_asks_and_gets_the_answer_as_text_test() -> Nil {
  use telegram <- with_telegram
  let person = linked(telegram)
  write(telegram, 2, "/start")
  let assert [started] = pass(telegram)
  assert string.contains(started, "Write a message to start.")
  let text = support.fresh("question")
  write(telegram, 3, text)
  assert pass(telegram) == []
  mattermost_support.finish(
    telegram.hub,
    mattermost_support.claim(telegram.hub, text),
  )
  let assert [reply] = pass(telegram)
  assert string.contains(reply, "\"text\":\"the answer\\nPrivate draft:")
  // The answer reads as text; only the draft is a block, to be copied.
  assert !string.contains(reply, "\"offset\":0,")
  assert string.contains(reply, "\"is_disabled\":true")
  let assert Ok(_) = telegram.context.conversations.find(person, "telegram")
  Nil
}

pub fn a_confirmation_is_answered_and_stop_ends_what_runs_test() -> Nil {
  use telegram <- with_telegram
  let approver = company_people.someone(telegram.hub.database, "Telegram user")
  let person = linked_to(telegram, approver.id)
  write(telegram, 2, "/stop")
  let assert [nothing] = pass(telegram)
  assert string.contains(nothing, "Nothing is running.")
  let text = support.fresh("confirmation")
  write(telegram, 3, text)
  assert pass(telegram) == []
  let turn = mattermost_support.claim(telegram.hub, text)
  assert send_support.send(telegram.context, turn, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(telegram.context, turn)
  let assert [card] = pass(telegram)
  let assert Ok(#(_, rest)) =
    string.split_once(card, "\"callback_data\":\"approve ")
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  press(telegram, "approve " <> value)
  // Telegram is told, or the button shows a clock.
  let assert Ok(Called("answerCallbackQuery", body)) =
    process.receive(telegram.stand.seen, 0)
  assert body == "{\"callback_query_id\":\"77\"}"
  let assert [approved] = pass(telegram)
  assert string.contains(approved, "Approved.")
  write(telegram, 5, "stop")
  // The same pass may already bring the end of the stopped turn.
  let assert [stopping, ..] = pass(telegram)
  assert string.contains(stopping, "Stopping.")
  let assert Ok(session) =
    telegram.context.conversations.find(person, "telegram")
  let assert Ok([entry]) =
    sessions.read_session(telegram.context.turns, session_id: session)
  let assert Some(found) = entry.turn
  assert found.state == sessions.Stopping || found.state == sessions.Stopped
}

pub fn the_agent_writes_first_after_a_yes_test() -> Nil {
  use telegram <- with_telegram
  let approver = company_people.someone(telegram.hub.database, "Telegram user")
  let _ = linked_to(telegram, approver.id)
  let hub = mattermost_support.Hub(..telegram.hub, context: telegram.context)
  let text = support.fresh("first")
  write(telegram, 2, text)
  assert pass(telegram) == []
  let turn = mattermost_support.claim(hub, text)
  let arguments = [
    #("call_id", json.string("c1")),
    #("tool", json.string("chat_message")),
    #("arguments", json.string("{\"text\":\"the build is green\"}")),
  ]
  let call = fn(turn: support.Turn) {
    support.call(telegram.context, turn, turn.token, "send", "send", arguments)
  }
  assert call(turn) == send_support.waiting
  let assert #(200, _) = send_support.wait(telegram.context, turn)
  let assert [card] = pass(telegram)
  let assert Ok(#(_, rest)) = string.split_once(card, "approve ")
  write(telegram, 3, "/approve " <> string.slice(rest, 0, 13))
  let assert [_] = pass(telegram)
  let next = mattermost_support.claim(hub, text)
  assert send_support.content(call(next)) == "sent to the chat of your person"
  let assert [sent] = said(telegram)
  assert string.contains(sent, "\"type\":\"pre\"")
  assert string.contains(sent, "the build is green")
}

pub fn a_message_changed_while_it_waits_starts_as_it_reads_now_test() -> Nil {
  use telegram <- with_telegram
  let _ = linked(telegram)
  let text = support.fresh("second thought")
  write(telegram, 2, "first thought")
  deliver(
    telegram,
    message(telegram, "edited_message", 2, [#("text", json.string(text))]),
  )
  assert pass(telegram) == []
  let _ = mattermost_support.claim(telegram.hub, text)
  Nil
}

pub fn files_go_both_ways_test() -> Nil {
  use telegram <- with_telegram
  let assert [Mattermost(api:, ..)] = telegram.context.chats
  assert api.file("F1") == Ok(Some(<<telegram_stand_in.file_content:utf8>>))
  assert api.file("big") == Ok(None)
  // An address that leaves the folder of the files is not asked.
  let assert Error(_) = api.file("outside")
  let chat = int.to_string(telegram.chat)
  let assert Ok(held) = api.upload(chat, "a \"b\".csv", <<"1;2":utf8>>)
  // Nothing is shown before it is sent.
  assert called(telegram, "sendDocument") == []
  assert api.send(chat, "", [held]) == Ok(Nil)
  let assert [sent] = called(telegram, "sendDocument")
  assert string.contains(sent, "filename=\"a _b_.csv\"")
  assert string.contains(sent, "1;2")
}

pub fn a_poll_with_another_token_takes_nothing_test() -> Nil {
  use telegram <- with_telegram
  let polled =
    mattermost.telegram_poll(
      telegram.hub.database,
      telegram.stand.url,
      "1:other",
      0,
      0,
    )
  let assert Error(reason) = polled
  assert !string.contains(string.inspect(reason), "other")
}

pub fn the_hub_polls_and_confirms_what_it_kept_test() -> Nil {
  use telegram <- with_telegram
  let update = message(telegram, "message", 1, [#("text", json.string("hi"))])
  process.send(telegram.stand.updates, Written(update.0, update.1))
  let assert Ok(listener) =
    long_poll.start(
      telegram.hub.database,
      telegram.stand.url,
      telegram_stand_in.token,
      wait_seconds: 0,
      again_ms: 100,
    )
  let confirmed = "\"offset\":" <> int.to_string(update.0 + 1)
  asked_with(telegram, confirmed, 200)
  process.unlink(listener.pid)
  process.send_abnormal_exit(listener.pid, "shutdown")
  let assert [reply] = pass(telegram)
  assert string.contains(reply, "not linked")
}

fn asked_with(telegram: Telegram, part: String, looks: Int) -> Nil {
  let assert True = looks > 0
  case process.receive(telegram.stand.seen, 5000) {
    Ok(Called("getUpdates", body)) ->
      case string.contains(body, part) {
        True -> Nil
        False -> asked_with(telegram, part, looks - 1)
      }
    Ok(Called(..)) -> asked_with(telegram, part, looks - 1)
    Error(Nil) -> panic as "no poll"
  }
}

pub fn telegram_takes_the_place_of_another_chat_test() -> Nil {
  let read = fn(values) {
    settings.read(support.reader(dict.from_list(values)))
  }
  let own = #("KUMONREN_TELEGRAM_TOKEN", "123:AbC_d-e")
  assert read([own]) == Ok([settings.Telegram("123:AbC_d-e")])
  assert read([#(own.0, "")]) == Ok([])
  // The token goes into the address of every call.
  use wrong <- list.each(["123", "abc:def", "123:a/b", "123:a?b", "1:2:3"])
  assert read([#(own.0, wrong)]) == Error(settings.NotSuchToken(own.0))
}
