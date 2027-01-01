//// Delivery into a shared thread is at most once; a direct chat retries.

import ffi
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost_shared_support as shared_chat
import hub/mattermost_support.{type Hub, type Person, Hub, Sent}
import hub/question_api
import hub/question_support
import hub/support
import mattermost
import mattermost_notice
import mattermost_rooms as rooms
import mist
import pog
import sessions

type Chat {
  Chat(hub: Hub, person: Person, surface: mattermost.Surface)
}

type Send =
  fn(String) -> Result(Nil, mattermost.ApiFailure)

/// A linked person whose messages are answered at the address of a thread.
fn in_thread(surface: mattermost.Surface, run: fn(Chat) -> Nil) -> Nil {
  use chat <- direct(surface)
  let id = support.fresh("room")
  let assert Ok(Nil) =
    rooms.see(chat.hub.database, surface, [rooms.Listed(id, id, False)])
  let channel =
    mattermost.Channel(..chat.person.channel, id: rooms.address(id, "root"))
  let person = mattermost_support.Person(..chat.person, channel:)
  run(Chat(..chat, person:))
}

fn direct(surface: mattermost.Surface, run: fn(Chat) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  let store = mattermost.postgres(hub.database, surface)
  let hub = mattermost_support.Hub(..hub, store:)
  support.drain(hub.context)
  run(Chat(hub, mattermost_support.linked(hub), surface))
  support.drain(hub.context)
}

/// The context whose chat answers each message to this person with `send`.
fn context(chat: Chat, posts: List(mattermost.Post), send: Send) -> Context {
  let channel = chat.person.channel
  let context =
    mattermost_support.with_mattermost(
      chat.hub,
      [mattermost_support.newer(channel)],
      list.map(posts, fn(post) { #(channel.id, post) }),
      fn(to, text) {
        process.send(chat.hub.sent, Sent(to, text))
        case to == channel.id {
          True -> send(text)
          False -> Ok(Nil)
        }
      },
    )
  let assert [Mattermost(store:, api:)] = context.chats
  let api = mattermost.Api(..api, surface: chat.surface)
  Context(..context, chats: [Mattermost(store:, api:)])
}

/// What one pass sends to the person.
fn pass(chat: Chat, send: Send) -> List(String) {
  poller.pass(context(chat, [], send))
  mattermost_support.said(chat.hub, chat.person)
}

/// The hub dies when the chat has the message and before anything is recorded.
fn dies_in_pass(chat: Chat) -> List(String) {
  let context = context(chat, [], fn(_) { panic as "the hub dies" })
  let assert [Mattermost(..) as bot] = context.chats
  // The lease of the dead pass runs out before the next one.
  let pid =
    process.spawn_unlinked(fn() {
      poller.pass_as(context, bot, "dead", lease_ms: 1)
    })
  let monitor = process.monitor(pid)
  let assert Ok(_) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive(20_000)
  process.sleep(10)
  mattermost_support.said(chat.hub, chat.person)
}

fn ask(chat: Chat) -> support.Turn {
  let text = support.fresh("message")
  let post = mattermost_support.post(chat.person, text)
  poller.pass(context(chat, [post], ok))
  mattermost_support.claim(chat.hub, text)
}

fn answered(chat: Chat, text: String) -> Nil {
  completed(chat, ask(chat), 1, text)
}

fn completed(
  chat: Chat,
  turn: support.Turn,
  claim_number: Int,
  text: String,
) -> Nil {
  let assert Ok(_) =
    sessions.complete_turn(
      chat.hub.context.turns,
      turn_id: turn.id,
      claim_number:,
      answer: "{\"text\":\"" <> text <> "\"}",
      private_draft: "",
    )
  Nil
}

/// An answer of three messages, one for each letter.
fn long(chat: Chat) -> Nil {
  ["a", "b", "c"]
  |> list.map(string.repeat(_, 3000))
  |> string.join("\\n")
  |> answered(chat, _)
}

fn letters(said: List(String)) -> List(String) {
  use text <- list.map(said)
  let assert Ok(letter) =
    list.find(["a", "b", "c"], fn(letter) {
      string.contains(text, string.repeat(letter, 100))
    })
  letter
}

fn ok(_text: String) -> Result(Nil, mattermost.ApiFailure) {
  Ok(Nil)
}

fn lost(_text: String) -> Result(Nil, mattermost.ApiFailure) {
  Error(mattermost_notice.no_reply(ffi.HttpTimeout))
}

/// The chat asks to slow down.
fn refused(_text: String) -> Result(Nil, mattermost.ApiFailure) {
  Error(mattermost.refused(429))
}

/// The second of three messages fails with `failure`.
fn second(failure: Send) -> Send {
  fn(text) {
    case string.contains(text, string.repeat("b", 100)) {
      True -> failure(text)
      False -> Ok(Nil)
    }
  }
}

pub fn a_lost_reply_is_not_sent_again_into_a_thread_test() -> Nil {
  use chat <- in_thread(mattermost.on_mattermost)
  answered(chat, "the answer")
  let assert [_] = pass(chat, lost)
  assert pass(chat, ok) == []
}

pub fn a_hub_that_dies_after_the_send_does_not_repeat_it_test() -> Nil {
  use chat <- in_thread(mattermost.on_mattermost)
  answered(chat, "the answer")
  let assert [_] = dies_in_pass(chat)
  assert pass(chat, ok) == []
}

pub fn a_refused_reply_is_sent_again_into_a_thread_test() -> Nil {
  use chat <- in_thread(mattermost.on_mattermost)
  answered(chat, "the answer")
  let assert [first] = pass(chat, refused)
  assert pass(chat, ok) == [first]
  assert pass(chat, ok) == []
}

fn lost_part_is_skipped(surface: mattermost.Surface) -> Nil {
  use chat <- in_thread(surface)
  long(chat)
  assert letters(pass(chat, second(lost))) == ["a", "b", "c"]
  assert pass(chat, ok) == []
}

fn refused_part_is_resumed(surface: mattermost.Surface) -> Nil {
  use chat <- in_thread(surface)
  long(chat)
  assert letters(pass(chat, second(refused))) == ["a", "b"]
  assert letters(pass(chat, ok)) == ["b", "c"]
  assert pass(chat, ok) == []
}

fn crash_resumes_after_the_part(surface: mattermost.Surface) -> Nil {
  use chat <- in_thread(surface)
  long(chat)
  assert letters(dies_in_pass(chat)) == ["a"]
  assert letters(pass(chat, ok)) == ["b", "c"]
}

pub fn slack_goes_on_after_a_lost_part_test() -> Nil {
  lost_part_is_skipped(mattermost.on_slack)
}

pub fn slack_resumes_at_a_refused_part_test() -> Nil {
  refused_part_is_resumed(mattermost.on_slack)
}

pub fn slack_resumes_after_the_part_of_a_crash_test() -> Nil {
  crash_resumes_after_the_part(mattermost.on_slack)
}

pub fn telegram_goes_on_after_a_lost_part_test() -> Nil {
  lost_part_is_skipped(mattermost.on_telegram)
}

pub fn telegram_resumes_at_a_refused_part_test() -> Nil {
  refused_part_is_resumed(mattermost.on_telegram)
}

pub fn telegram_resumes_after_the_part_of_a_crash_test() -> Nil {
  crash_resumes_after_the_part(mattermost.on_telegram)
}

fn waiting(chat: Chat) -> support.Turn {
  let turn = ask(chat)
  question_support.waits(chat.hub.context, turn, question_support.arguments)
  turn
}

pub fn a_lost_card_is_not_shown_again_in_a_thread_test() -> Nil {
  use chat <- in_thread(mattermost.on_mattermost)
  let _ = waiting(chat)
  let assert [_] = pass(chat, lost)
  assert pass(chat, ok) == []
}

pub fn a_card_of_a_crash_is_not_shown_again_in_a_thread_test() -> Nil {
  use chat <- in_thread(mattermost.on_mattermost)
  let _ = waiting(chat)
  let assert [_] = dies_in_pass(chat)
  assert pass(chat, ok) == []
  assert pass(chat, ok) == []
}

pub fn a_refused_card_is_shown_again_in_a_thread_test() -> Nil {
  use chat <- in_thread(mattermost.on_mattermost)
  let _ = waiting(chat)
  let assert [card] = pass(chat, refused)
  assert pass(chat, ok) == [card]
  assert pass(chat, ok) == []
}

fn gone(_text: String) -> Result(Nil, mattermost.ApiFailure) {
  Error(mattermost.refused(403))
}

fn closes_at_a_final_refusal(
  place: fn(mattermost.Surface, fn(Chat) -> Nil) -> Nil,
  asked: fn(Chat) -> Nil,
) -> Nil {
  use chat <- place(mattermost.on_mattermost)
  asked(chat)
  let assert [_] = pass(chat, gone)
  assert pass(chat, gone) == []
  assert pass(chat, ok) == []
}

pub fn an_answer_that_the_chat_refuses_for_good_is_sent_once_test() -> Nil {
  let answered = fn(chat) { answered(chat, "the answer") }
  closes_at_a_final_refusal(in_thread, answered)
  closes_at_a_final_refusal(direct, answered)
}

pub fn a_card_that_the_chat_refuses_for_good_is_sent_once_test() -> Nil {
  let waiting = fn(chat) {
    let _ = waiting(chat)
    Nil
  }
  closes_at_a_final_refusal(in_thread, waiting)
  closes_at_a_final_refusal(direct, waiting)
}

/// The chat has refused what waits for the person for so many hours more.
fn refused_for(chat: Chat, hours: Int) -> Nil {
  aged(
    chat,
    hours,
    "update mattermost.post set failing_since = failing_since - make_interval(hours => $1) where channel_id = $2 and done_at is null",
  )
}

/// Nothing was tried for so many hours.
fn untried_for(chat: Chat, hours: Int) -> Nil {
  aged(
    chat,
    hours,
    "update mattermost.post set failing_since = failing_since - make_interval(hours => $1), failed_at = failed_at - make_interval(hours => $1) where channel_id = $2 and done_at is null",
  )
}

fn aged(chat: Chat, hours: Int, query: String) -> Nil {
  let assert Ok(pog.Returned(count: 1, ..)) =
    pog.query(query)
    |> pog.parameter(pog.int(hours))
    |> pog.parameter(pog.text(chat.person.channel.id))
    |> pog.execute(chat.hub.database)
  Nil
}

pub fn a_chat_that_takes_nothing_for_six_hours_is_given_up_test() -> Nil {
  use chat <- direct(mattermost.on_mattermost)
  answered(chat, "the answer")
  let assert [first] = pass(chat, refused)
  refused_for(chat, 5)
  assert pass(chat, refused) == [first]
  refused_for(chat, 2)
  assert pass(chat, refused) == [first]
  assert pass(chat, ok) == []
}

pub fn hours_in_which_nothing_was_tried_give_nothing_up_test() -> Nil {
  use chat <- direct(mattermost.on_mattermost)
  answered(chat, "the answer")
  let assert [first] = pass(chat, refused)
  untried_for(chat, 60)
  assert pass(chat, refused) == [first]
  assert pass(chat, refused) == [first]
  assert pass(chat, ok) == [first]
}

/// The question of `waiting` is answered on the web, and the turn ends.
fn goes_on(chat: Chat, turn: support.Turn) -> Nil {
  let Hub(context:, database:, ..) = chat.hub
  let assert Some(id) = question_support.card_of_open(database, turn.id)
  let session = mattermost_support.session(chat.hub, chat.person)
  let to = question_api.Target(chat.person.id, session, turn.id, id)
  let assert Ok(_) = question_api.settle(context, to, "December")
  let assert [entry] = mattermost_support.entries(chat.hub, chat.person)
  let _ = mattermost_support.claim(chat.hub, entry.text)
  completed(chat, turn, 2, "the answer")
}

fn answer_comes_after_a_card(
  place: fn(mattermost.Surface, fn(Chat) -> Nil) -> Nil,
  card_fails: fn(Chat) -> Nil,
) -> Nil {
  use chat <- place(mattermost.on_mattermost)
  let turn = waiting(chat)
  card_fails(chat)
  assert pass(chat, ok) == []
  goes_on(chat, turn)
  let assert [answer] = pass(chat, refused)
  assert string.contains(answer, "the answer")
  assert pass(chat, ok) == [answer]
  assert pass(chat, ok) == []
}

pub fn an_answer_comes_after_a_card_that_the_chat_refused_for_good_test() -> Nil {
  let card_fails = fn(chat) {
    let assert [_] = pass(chat, gone)
    Nil
  }
  answer_comes_after_a_card(in_thread, card_fails)
  answer_comes_after_a_card(direct, card_fails)
}

pub fn an_answer_comes_after_a_card_that_was_given_up_test() -> Nil {
  use chat <- answer_comes_after_a_card(direct)
  let assert [_] = pass(chat, refused)
  refused_for(chat, 7)
  let assert [_] = pass(chat, refused)
  Nil
}

pub fn a_direct_chat_gets_a_lost_reply_again_test() -> Nil {
  use chat <- direct(mattermost.on_mattermost)
  answered(chat, "the answer")
  let assert [first] = pass(chat, lost)
  assert pass(chat, ok) == [first]
}

pub fn a_direct_chat_gets_a_lost_card_again_test() -> Nil {
  use chat <- direct(mattermost.on_mattermost)
  let _ = waiting(chat)
  let assert [card] = pass(chat, lost)
  assert pass(chat, ok) == [card]
}

/// The lease of the first hub runs out in its first send, and another one runs.
fn two_hubs_send_each_part_once(surface: mattermost.Surface) -> Nil {
  use chat <- in_thread(surface)
  long(chat)
  let other = context(chat, [], ok)
  let slow =
    context(chat, [], fn(text) {
      case string.contains(text, string.repeat("a", 100)) {
        True -> {
          process.sleep(10)
          poller.pass(other)
        }
        False -> Nil
      }
      Ok(Nil)
    })
  let assert [bot] = slow.chats
  poller.pass_as(slow, bot, "slow", lease_ms: 1)
  assert letters(mattermost_support.said(chat.hub, chat.person))
    == ["a", "b", "c"]
}

pub fn slack_gets_each_part_once_from_two_hubs_test() -> Nil {
  two_hubs_send_each_part_once(mattermost.on_slack)
}

pub fn telegram_gets_each_part_once_from_two_hubs_test() -> Nil {
  two_hubs_send_each_part_once(mattermost.on_telegram)
}

/// The parts of one message outlast the lease, though each of them does not.
pub fn a_part_refused_after_the_first_lease_is_sent_again_test() -> Nil {
  use chat <- in_thread(mattermost.on_telegram)
  long(chat)
  let other = context(chat, [], ok)
  let slow =
    context(chat, [], fn(text) {
      process.sleep(1200)
      case string.contains(text, string.repeat("b", 100)) {
        True -> {
          poller.pass(other)
          Error(mattermost.refused(429))
        }
        False -> Ok(Nil)
      }
    })
  let assert [bot] = slow.chats
  poller.pass_as(slow, bot, "slow", lease_ms: 2000)
  let refused = mattermost_support.said(chat.hub, chat.person)
  assert letters(refused) == ["a", "b"]
  assert letters(pass(chat, ok)) == ["b", "c"]
}

/// What a hub that read the post before another one wrote to it may still do.
pub fn a_late_hub_wins_no_intent_and_moves_nothing_back_test() -> Nil {
  use chat <- in_thread(mattermost.on_mattermost)
  let store = chat.hub.store
  answered(chat, "the answer")
  let assert Ok([message]) = mattermost.pending(store)
  let post = message.post_id

  assert mattermost_notice.sending_part(store, post, 1) == Ok(True)
  assert mattermost_notice.sending_part(store, post, 1) == Ok(False)
  let assert Ok(Nil) = mattermost.part_sent(store, post, 1)
  assert mattermost_notice.sending_part(store, post, 2) == Ok(True)
  let assert Ok(Nil) = mattermost_notice.part_refused(store, post, 1)
  let assert Ok(Nil) = mattermost.part_sent(store, post, 0)
  assert mattermost.sent_parts(store, post) == Ok(2)

  assert mattermost_notice.sending_card(store, post, "", "one", "d") == Ok(True)
  assert mattermost_notice.sending_card(store, post, "", "one", "d")
    == Ok(False)
  assert mattermost_notice.sending_card(store, post, "one", "two", "d")
    == Ok(True)
  let assert Ok(Nil) = mattermost.card_sent(store, post, "one", "d")
  let assert Ok(Nil) = mattermost_notice.card_refused(store, post, "one")
  assert mattermost_notice.sending_card(store, post, "one", "three", "d")
    == Ok(False)
}

/// A thread of a direct message of Slack is `D...:<ts>`, and stays direct.
pub fn a_thread_of_a_slack_direct_message_gets_a_lost_reply_again_test() -> Nil {
  use chat <- direct(mattermost.on_slack)
  let id = rooms.address(support.fresh("D"), "1.000001")
  let channel = mattermost.Channel(..chat.person.channel, id:)
  let chat =
    Chat(..chat, person: mattermost_support.Person(..chat.person, channel:))
  answered(chat, "the answer")
  let assert [first] = pass(chat, lost)
  assert pass(chat, ok) == [first]
}

/// The whole way of a mention in a channel.
pub fn the_answer_to_a_mention_is_not_repeated_when_its_reply_is_lost_test() -> Nil {
  use shared <- shared_chat.shared
  let person = shared_chat.person(shared, True)
  let marker = support.fresh("marker")
  let post = shared_chat.post(person, "", "@kumonren " <> marker)
  shared_chat.pass(shared, [post])
  let #(turn, _) = shared_chat.claim(shared, marker)
  mattermost_support.finish(shared.hub, turn)
  let context = shared_chat.context(shared, [post])
  let assert [Mattermost(store:, api:)] = context.chats
  let send = fn(to, text, _) {
    process.send(shared.hub.sent, Sent(to, text))
    Error(mattermost_notice.no_reply(ffi.HttpBroken))
  }
  let api = mattermost.Api(..api, send:)
  poller.pass(Context(..context, chats: [Mattermost(store:, api:)]))
  let assert [_] = shared_chat.sent(shared)
  shared_chat.pass(shared, [post])
  assert shared_chat.sent(shared) == []
}

/// A chat that takes every request but the one with the letter `b`.
fn refusing_b(run: fn(String) -> Nil) -> Nil {
  let port = process.new_subject()
  let handler = fn(incoming: Request(mist.Connection)) {
    let assert Ok(read) = mist.read_body(incoming, 100_000)
    let assert Ok(body) = bit_array.to_string(read.body)
    let status = case string.contains(body, string.repeat("b", 100)) {
      True -> 429
      False -> 200
    }
    response.new(status)
    |> response.set_body(
      mist.Bytes(bytes_tree.from_string("{\"ok\":true,\"result\":{}}")),
    )
  }
  let assert Ok(server) =
    mist.new(handler)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  run("http://127.0.0.1:" <> int.to_string(at))
  process.unlink(server.pid)
  process.send_abnormal_exit(server.pid, "done")
}

/// A card is not cut beforehand, so one `send` can take several requests.
fn cut_in_two(api: mattermost.Api) -> Nil {
  let a = string.repeat("a", 3000)
  let b = string.repeat("b", 3000)
  let assert Error(failure) = api.send("1", a <> "\n" <> b, [])
  assert !mattermost_notice.surely_not_sent(failure)
  let assert Error(failure) = api.send("1", b <> "\n" <> a, [])
  assert mattermost_notice.surely_not_sent(failure)
}

pub fn slack_may_have_a_message_refused_half_way_test() -> Nil {
  use hub <- mattermost_support.hub
  use url <- refusing_b
  cut_in_two(mattermost.slack_at(
    hub.database,
    api: url,
    files: url,
    token: "token",
  ))
}

pub fn telegram_may_have_a_message_refused_half_way_test() -> Nil {
  use hub <- mattermost_support.hub
  use url <- refusing_b
  cut_in_two(mattermost.telegram(hub.database, api: url, token: "token"))
}
