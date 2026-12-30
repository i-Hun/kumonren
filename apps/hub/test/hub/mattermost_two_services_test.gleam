//// One hub with Mattermost and Telegram, each against a stand-in: what the
//// person presses on one chat settles only the question asked there.

import approvals
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleam/time/timestamp
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/long_poll
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person}
import hub/send_record
import hub/send_support
import hub/support
import hub/telegram_stand_in.{type Stand, Called, Written}
import mattermost
import mattermost_press
import mist
import wisp/simulate

const token = "bot-token"

type Both {
  Both(
    hub: Hub,
    context: Context,
    telegram: Stand,
    /// The number of the person in Telegram.
    number: Int,
    person: Person,
    /// What the hub posted to Mattermost with buttons.
    posted: Subject(String),
    plain: Subject(mattermost_support.Sent),
  )
}

/// A Mattermost that takes posts and tells their bodies.
fn server(posted: Subject(String)) -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(asked) {
      let assert Ok(read) = mist.read_body(asked, 100_000)
      let assert Ok(body) = bit_array.to_string(read.body)
      process.send(posted, body)
      response.new(201)
      |> response.set_body(mist.Bytes(bytes_tree.from_string("{\"id\":\"p\"}")))
    })
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  "http://127.0.0.1:" <> int.to_string(at)
}

/// The two bots, Mattermost with these new messages of the person.
fn chats(both: Both, texts: List(String)) -> List(context.Mattermost) {
  let posts = list.map(texts, mattermost_support.post(both.person, _))
  let listed =
    mattermost_support.with_mattermost(
      both.hub,
      [mattermost_support.newer(both.person.channel)],
      list.map(posts, fn(post) { #(both.person.channel.id, post) }),
      fn(channel, text) {
        process.send(both.plain, mattermost_support.Sent(channel, text))
        Ok(Nil)
      },
    )
  let assert [bot] = listed.chats
  let api =
    mattermost_press.with_buttons(
      bot.api,
      both.hub.database,
      server(both.posted),
      token,
      "https://hub.example/webhooks/mattermost",
    )
  let assert [_, telegram] = both.context.chats
  [Mattermost(bot.store, api), telegram]
}

/// A pass of both bots; what each chat was told.
fn pass(both: Both, texts: List(String)) -> #(List(String), List(String)) {
  poller.pass(Context(..both.context, chats: chats(both, texts)))
  let here =
    mattermost_support.drain(both.plain)
    |> list.filter(fn(sent) { sent.channel == both.person.channel.id })
    |> list.map(fn(sent) { sent.text })
  let cards =
    mattermost_support.drain(both.posted)
    |> list.filter(string.contains(_, both.person.channel.id))
  #(list.append(here, cards), told(both))
}

fn told(both: Both) -> List(String) {
  mattermost_support.drain(both.telegram.seen)
  |> list.filter_map(fn(seen) {
    let Called(method, body) = seen
    let mine = string.contains(body, int.to_string(both.number))
    case method == "sendMessage" && mine {
      True -> Ok(body)
      False -> Error(Nil)
    }
  })
}

/// Passes until Telegram is told something: its listener takes its time.
fn until_told(both: Both, looks: Int) -> String {
  let assert True = looks > 0
  case pass(both, []).1 {
    [first, ..] -> first
    [] -> {
      process.sleep(100)
      until_told(both, looks - 1)
    }
  }
}

fn telegram_update(
  both: Both,
  kind: String,
  fields: List(#(String, json.Json)),
) -> Int {
  // Telegram numbers updates upwards: a lower one counts as confirmed.
  let #(seconds, nanoseconds) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let id = seconds * 1_000_000 + nanoseconds / 1000
  let update =
    json.object([
      #("update_id", json.int(id)),
      #(kind, json.object(fields)),
    ])
  process.send(both.telegram.updates, Written(id, update))
  id
}

fn account(both: Both) -> #(String, json.Json) {
  #("id", json.int(both.number))
}

fn private_chat(both: Both) -> #(String, json.Json) {
  #("chat", json.object([account(both), #("type", json.string("private"))]))
}

fn write(both: Both, number: Int, text: String) -> Int {
  telegram_update(both, "message", [
    #("message_id", json.int(number)),
    #("date", json.int(both.context.clock.now())),
    private_chat(both),
    #("from", json.object([account(both), #("is_bot", json.bool(False))])),
    #("text", json.string(text)),
  ])
}

fn press_on_telegram(both: Both, value: String) -> Int {
  telegram_update(both, "callback_query", [
    #("id", json.string(support.fresh("query"))),
    #("from", json.object([account(both)])),
    #("message", json.object([private_chat(both)])),
    #("data", json.string(value)),
  ])
}

/// The server posts a press of a button of this card to the hub.
fn press_on_mattermost(both: Both, value: String) -> Nil {
  let channel = both.person.channel.id
  let context =
    Context(
      ..both.context,
      presses: Some(mattermost_press.receive(
        both.hub.database,
        token,
        fn(_, _) { Ok(Some(both.person.account)) },
        _,
      )),
    )
  let body =
    json.object([
      #("user_id", json.string(both.person.account)),
      #("channel_id", json.string(channel)),
      #("post_id", json.string(support.fresh("post"))),
      #(
        "context",
        json.object([
          #("value", json.string(value)),
          #("seal", json.string(mattermost_press.seal(token, channel, value))),
        ]),
      ),
    ])
  let answer =
    simulate.request(http.Post, "/webhooks/mattermost")
    |> simulate.json_body(body)
    |> support.send(context, _)
  assert answer == #(200, "{}")
}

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

/// The value after `before` in the body of a card.
fn value(card: String, before: String) -> String {
  let assert Ok(#(_, rest)) = string.split_once(card, before)
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  value
}

fn with_both(run: fn(Both) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  use stand <- telegram_stand_in.run
  let approver = company_people.someone(hub.database, "Two chats")
  let person = mattermost_support.linked_to(hub, approver.id)
  let api =
    mattermost.telegram(
      hub.database,
      api: stand.url,
      token: telegram_stand_in.token,
    )
  let telegram = Mattermost(mattermost.postgres(hub.database, api.surface), api)
  let assert [mm] =
    mattermost_support.with_mattermost(hub, [], [], fn(_, _) { Ok(Nil) }).chats
  let context = Context(..hub.context, chats: [mm, telegram])
  // What the hub runs to hear Telegram.
  let assert Ok(listener) =
    long_poll.start(
      hub.database,
      stand.url,
      telegram_stand_in.token,
      wait_seconds: 0,
      again_ms: 50,
    )
  let both =
    Both(
      hub:,
      context:,
      telegram: stand,
      number: unique(),
      person:,
      posted: process.new_subject(),
      plain: process.new_subject(),
    )
  let assert Ok(code) = mattermost.issue_code(telegram.store, approver.id)
  let _ = write(both, 1, "/link " <> code)
  assert string.contains(until_told(both, 100), "This account is linked")
  run(both)
  process.unlink(listener.pid)
  process.send_abnormal_exit(listener.pid, "shutdown")
}

pub fn a_press_on_one_chat_leaves_the_question_of_the_other_test() -> Nil {
  use both <- with_both
  let asking = mattermost_support.Hub(..both.hub, context: both.context)
  // A question asked from Mattermost, and then one from Telegram.
  let here = support.fresh("here")
  assert pass(both, [here]) == #([], [])
  let first = mattermost_support.claim(asking, here)
  assert send_support.send(both.context, first, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(both.context, first)
  let assert #([card], []) = pass(both, [])
  let there = support.fresh("there")
  kept(both, write(both, 2, there), 200)
  assert pass(both, []) == #([], [])
  let second = mattermost_support.claim(asking, there)
  assert send_support.send(both.context, second, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(both.context, second)
  let asked = until_told(both, 100)
  let approve = value(card, "\"value\":\"")
  let deny = "deny " <> value(asked, "\"callback_data\":\"deny ")
  let state = fn(turn: support.Turn) {
    let id = send_record.request_id(turn.id, "c1")
    let assert Ok(Some(question)) =
      approvals.find_question(both.hub.database, id)
    question.state
  }
  // The button of one chat answers nothing on the other.
  let _ = press_on_telegram(both, approve)
  assert string.contains(until_told(both, 100), "No such confirmation.")
  assert state(first) == approvals.Open && state(second) == approvals.Open
  let _ = press_on_telegram(both, deny)
  assert string.contains(until_told(both, 100), "Denied.")
  assert state(first) == approvals.Open && state(second) == approvals.Denial
  press_on_mattermost(both, approve)
  let assert #([answer], []) = pass(both, [])
  assert string.contains(answer, "Approved.")
  assert state(first) == approvals.Approved && state(second) == approvals.Denial
}

/// Waits until the listener has kept the update and asks for the next one.
fn kept(both: Both, update: Int, looks: Int) -> Nil {
  let assert True = looks > 0
  let confirmed = "\"offset\":" <> int.to_string(update + 1)
  case process.receive(both.telegram.seen, 5000) {
    Ok(Called("getUpdates", body)) ->
      case string.contains(body, confirmed) {
        True -> Nil
        False -> kept(both, update, looks - 1)
      }
    Ok(Called(..)) -> kept(both, update, looks - 1)
    Error(Nil) -> panic as "no poll"
  }
}
