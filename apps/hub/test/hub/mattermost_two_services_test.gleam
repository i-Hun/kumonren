//// One hub with Mattermost and Telegram, each against a stand-in: what the
//// person presses on one chat settles only the question asked there.

import approvals
import gleam/dict
import gleam/erlang/process
import gleam/http
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp
import hub/company_people
import hub/config
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/long_poll
import hub/mattermost/poller
import hub/mattermost/settings
import hub/mattermost_stand_in
import hub/mattermost_support.{type Hub, type Person, Person}
import hub/send_record
import hub/send_support
import hub/support
import hub/telegram_stand_in.{type Stand, Called, Written}
import hub/trigger_loop
import mattermost
import mattermost_press
import pog
import triggers
import wisp/simulate

type Both {
  Both(
    hub: Hub,
    context: Context,
    telegram: Stand,
    /// The number of the person in Telegram.
    number: Int,
    person: Person,
    mattermost: mattermost_stand_in.Stand,
  )
}

/// The next post of the bot in Mattermost that says this.
fn posted(both: Both, saying: String) -> String {
  let assert Ok(body) = process.receive(both.mattermost.posted, 10_000)
    as "the bot posts in Mattermost"
  case string.contains(body, saying) {
    True -> body
    False -> posted(both, saying)
  }
}

fn here(both: Both, text: String) -> Nil {
  mattermost_stand_in.write(both.mattermost, both.person, text)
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

/// Waits until Telegram is told something.
fn until_told(both: Both, looks: Int) -> String {
  let assert True = looks > 0
  case told(both) {
    [first, ..] -> first
    [] -> {
      process.sleep(100)
      until_told(both, looks - 1)
    }
  }
}

/// Waits until the poller has made a turn of what was written.
fn until_claimed(both: Both, text: String, looks: Int) -> support.Turn {
  let assert True = looks > 0
  let key = support.fresh("claim")
  let #(status, body) = support.claim(both.context, key)
  case status == 200 && support.text_of(body, "question") == text {
    True ->
      support.Turn(
        id: support.text_of(body, "turn_id"),
        token: support.text_of(body, "token"),
        claim_key: key,
      )
    False -> {
      process.sleep(50)
      until_claimed(both, text, looks - 1)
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

/// The server posts a press of a button of this card to the hub, in the name
/// of `account`.
fn press_on_mattermost(
  both: Both,
  account: String,
  value: String,
) -> #(Int, String) {
  let channel = both.person.channel.id
  let seal = mattermost_press.seal(mattermost_stand_in.token, channel, value)
  let body =
    json.object([
      #("user_id", json.string(account)),
      #("channel_id", json.string(channel)),
      #("post_id", json.string("card" <> int.to_string(unique()))),
      #(
        "context",
        json.object([
          #("value", json.string(value)),
          #("seal", json.string(seal)),
        ]),
      ),
    ])
  simulate.request(http.Post, "/webhooks/mattermost")
  |> simulate.json_body(body)
  |> support.send(both.context, _)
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

/// The bots of the two chats as the hub builds them from its settings. The hub
/// takes only an `https` address of Mattermost and knows one address of the Bot
/// API, so the addresses of the stand-ins are put in here.
fn with_both(run: fn(Both) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  use stand <- telegram_stand_in.run
  // A poller of the test before may have been stopped in the middle of a pass.
  let assert Ok(_) =
    pog.query("delete from mattermost.pass") |> pog.execute(hub.database)
  let approver = company_people.someone(hub.database, "Two chats")
  let person = as_mattermost_writes_ids(approver.id)
  mattermost_support.link(hub, person.account, person.id)
  use server <- mattermost_stand_in.run(person)
  let set =
    list.append(support.settings(), [
      #("KUMONREN_MATTERMOST_URL", "https://chat.example"),
      #("KUMONREN_MATTERMOST_TOKEN", mattermost_stand_in.token),
      #("KUMONREN_PUBLIC_URL", "https://hub.example"),
      #("KUMONREN_TELEGRAM_TOKEN", telegram_stand_in.token),
    ])
  let assert Ok(read) = config.read(support.reader(dict.from_list(set)))
  let chats =
    list.map(read.chats, fn(chat) {
      case chat {
        settings.Mattermost(..) -> settings.Mattermost(..chat, url: server.url)
        settings.Telegram(..)
        | settings.Slack(..)
        | settings.Discord(..)
        | settings.Teams(..)
        | settings.WhatsApp(..) -> chat
      }
    })
  let configured =
    context.build(hub.database, config.Config(..read, chats:), None)
  let assert [mm, telegram] = configured.chats
  let api =
    mattermost.telegram(
      hub.database,
      api: stand.url,
      token: telegram_stand_in.token,
    )
  let telegram = Mattermost(telegram.store, api)
  let live =
    Context(..hub.context, chats: [mm, telegram], presses: configured.presses)
  let assert Ok(listener) =
    long_poll.start(
      hub.database,
      stand.url,
      telegram_stand_in.token,
      wait_seconds: 0,
      again_ms: 50,
    )
  let assert Ok(of_mattermost) = poller.start(live, mm, period_ms: 200)
  let assert Ok(of_telegram) = poller.start(live, telegram, period_ms: 200)
  let both =
    Both(
      hub:,
      context: live,
      telegram: stand,
      number: unique(),
      person:,
      mattermost: server,
    )
  let assert Ok(code) = mattermost.issue_code(telegram.store, approver.id)
  let _ = write(both, 1, "/link " <> code)
  assert string.contains(until_told(both, 100), "This account is linked")
  run(both)
  list.each([listener.pid, of_mattermost.pid, of_telegram.pid], fn(pid) {
    process.unlink(pid)
    process.send_abnormal_exit(pid, "shutdown")
  })
}

/// The ids of Mattermost are letters and digits only, and the hub asks for no
/// other in an address.
fn as_mattermost_writes_ids(person_id: String) -> Person {
  let fresh = mattermost_support.person()
  let plain = fn(id) {
    string.lowercase(id)
    |> string.to_graphemes
    |> list.filter(string.contains("abcdefghijklmnopqrstuvwxyz0123456789", _))
    |> string.concat
  }
  let account = plain(fresh.account)
  let channel =
    mattermost.Channel(
      ..fresh.channel,
      id: plain(fresh.channel.id),
      name: account <> "__" <> mattermost_support.bot,
    )
  Person(id: person_id, account:, channel:)
}

/// The questions of one turn asked from each chat, both waiting.
type Pair {
  Pair(
    of_mattermost: support.Turn,
    of_telegram: support.Turn,
    card: String,
    asked: String,
  )
}

fn two_questions(both: Both) -> Pair {
  let from_here = support.fresh("here")
  here(both, from_here)
  let first = until_claimed(both, from_here, 200)
  assert send_support.send(both.context, first, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(both.context, first)
  let card = posted(both, "\"actions\"")
  let from_there = support.fresh("there")
  let _ = write(both, 2, from_there)
  let second = until_claimed(both, from_there, 200)
  assert send_support.send(both.context, second, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(both.context, second)
  Pair(first, second, card, until_told(both, 100))
}

fn state(both: Both, turn: support.Turn) -> approvals.QuestionState {
  let id = send_record.request_id(turn.id, "c1")
  let assert Ok(Some(question)) = approvals.find_question(both.hub.database, id)
  question.state
}

pub fn a_press_on_one_chat_leaves_the_question_of_the_other_test() -> Nil {
  use both <- with_both
  let pair = two_questions(both)
  let approve = value(pair.card, "\"value\":\"")
  let deny = "deny " <> value(pair.asked, "\"callback_data\":\"deny ")
  let states = fn() {
    #(state(both, pair.of_mattermost), state(both, pair.of_telegram))
  }
  // The button of one chat answers nothing on the other.
  let _ = press_on_telegram(both, approve)
  assert string.contains(until_told(both, 100), "No such confirmation.")
  assert states() == #(approvals.Open, approvals.Open)
  let _ = press_on_telegram(both, deny)
  assert string.contains(until_told(both, 100), "Denied.")
  assert states() == #(approvals.Open, approvals.Denial)
  // Mattermost says whose channel it is: nobody else presses there.
  let assert #(401, _) = press_on_mattermost(both, "someone-else", approve)
  process.sleep(300)
  assert states() == #(approvals.Open, approvals.Denial)
  let assert #(200, "{}") =
    press_on_mattermost(both, both.person.account, approve)
  let _ = posted(both, "Approved.")
  assert states() == #(approvals.Approved, approvals.Denial)
}

pub fn the_other_way_round_each_press_settles_its_own_question_test() -> Nil {
  use both <- with_both
  let pair = two_questions(both)
  let deny = "deny " <> value(pair.card, "\"value\":\"deny ")
  let approve = "approve " <> value(pair.asked, "\"callback_data\":\"approve ")
  let states = fn() {
    #(state(both, pair.of_mattermost), state(both, pair.of_telegram))
  }
  let assert #(200, "{}") = press_on_mattermost(both, both.person.account, deny)
  let _ = posted(both, "Denied.")
  assert states() == #(approvals.Denial, approvals.Open)
  let _ = press_on_telegram(both, approve)
  assert string.contains(until_told(both, 100), "Approved.")
  assert states() == #(approvals.Denial, approvals.Approved)
}

/// Telegram was written last when it was linked, Mattermost after that.
pub fn a_scheduled_result_goes_to_the_chat_written_last_test() -> Nil {
  use both <- with_both
  let assert [mm, telegram] = both.context.chats
  let holds = fn(store, trigger) {
    let assert Ok(pending) = mattermost.pending(store)
    list.any(pending, fn(post) { string.contains(post.post_id, trigger) })
  }
  let first = scheduled(both)
  assert #(holds(mm.store, first), holds(telegram.store, first))
    == #(False, True)
  let text = support.fresh("here")
  here(both, text)
  let _ = until_claimed(both, text, 200)
  let second = scheduled(both)
  assert #(holds(mm.store, second), holds(telegram.store, second))
    == #(True, False)
}

/// Starts a run that is due and reports to the chat; the id of its trigger.
fn scheduled(both: Both) -> String {
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let assert Ok(id) =
    triggers.create(
      both.hub.database,
      person_id: both.person.id,
      draft: triggers.draft(
        None,
        "Morning report",
        support.fresh("what is new"),
        None,
        triggers.once(now - 5),
        None,
        triggers.chat,
      ),
      now: now - 9,
    )
  trigger_loop.pass(both.context, now:)
  id
}
