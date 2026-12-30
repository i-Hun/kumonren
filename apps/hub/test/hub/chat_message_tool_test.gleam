//// The tool `chat_message`: the agent writes first to the chat of its person,
//// after a yes where the person asks for one, and once.

import autonomy_store
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/action_log_support
import hub/approval_target
import hub/autonomy
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost_support.{type Hub, type Person}
import hub/send_record
import hub/send_support
import hub/support.{type Turn}
import mattermost
import person_autonomy
import pog

const message = "the build is green"

const arguments = "{\"text\":\"the build is green\"}"

fn call(
  context: Context,
  turn: Turn,
  id: String,
  text: String,
) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "send", [
    #("call_id", json.string(id)),
    #("tool", json.string("chat_message")),
    #("arguments", json.string(text)),
  ])
}

/// A turn of the chat of this person, claimed from a hub that has the chat.
fn started(hub: Hub, person: Person, context: Context) -> #(String, Turn) {
  let text = support.fresh("task")
  mattermost_support.pass(hub, person, [mattermost_support.post(person, text)])
  let turn =
    mattermost_support.claim(mattermost_support.Hub(..hub, context:), text)
  let _ = mattermost_support.said(hub, person)
  level(context, person, person_autonomy.Limited)
  #(text, turn)
}

fn level(context: Context, person: Person, mode: person_autonomy.Mode) -> Nil {
  let assert Ok(Nil) =
    autonomy_store.choose_mode(context.database, person.id, mode)
  Nil
}

pub fn full_and_yolo_send_at_once_and_keep_the_text_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = Context(..chat(hub, person, Ok(Nil)), autonomy: autonomy.Full)
  let #(_, turn) = started(hub, person, context)
  let block = mattermost.code_block(mattermost.on_mattermost, message)
  list.each([person_autonomy.Full, person_autonomy.Yolo], fn(mode) {
    level(context, person, mode)
    let start = action_log_support.mark(context.database)
    let id = support.fresh("c")
    let answer = fn() {
      send_support.content(call(context, turn, id, arguments))
    }
    assert answer() == "sent to the chat of your person"
    assert answer() == "sent to the chat of your person"
    assert mattermost_support.said(hub, person) == [block]
    let entries =
      action_log_support.after(context.database, start)
      |> action_log_support.named("agent.unasked")
    assert list.length(entries) == 1
    // What was sent answers whatever the person chooses later.
    level(context, person, person_autonomy.Limited)
    assert answer() == "sent to the chat of your person"
    assert mattermost_support.said(hub, person) == []
  })
  let assert Ok(Nil) = mattermost.unlink(hub.store, person.id)
  Nil
}

pub fn the_person_and_the_installation_can_ask_about_messages_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = Context(..chat(hub, person, Ok(Nil)), autonomy: autonomy.Full)
  let #(_, turn) = started(hub, person, context)
  level(context, person, person_autonomy.Yolo)
  let held = Context(..context, autonomy: autonomy.Reversible)
  assert call(held, turn, "c1", arguments) == send_support.waiting
  let assert Ok(Nil) =
    autonomy_store.set_aspect(
      context.database,
      person: person.id,
      level: person_autonomy.Unlimited,
      aspect: person_autonomy.Message,
      value: person_autonomy.AskMe,
    )
  assert call(context, turn, "c2", arguments) == send_support.waiting
  assert mattermost_support.said(hub, person) == []
}

/// The text that may have arrived is not sent again, nor is it asked about.
pub fn an_unknown_outcome_without_a_question_stays_unknown_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context =
    Context(
      ..chat(hub, person, Error(mattermost.refused(500))),
      autonomy: autonomy.Full,
    )
  let #(_, turn) = started(hub, person, context)
  level(context, person, person_autonomy.Full)
  let unknown = fn() {
    send_support.content(call(context, turn, "c1", arguments))
    |> string.starts_with("outcome unknown")
  }
  assert unknown()
  assert unknown()
  assert list.length(mattermost_support.said(hub, person)) == 1
}

/// The Mattermost of the person, which answers a message as `reply`.
fn chat(
  hub: Hub,
  person: Person,
  reply: Result(Nil, mattermost.ApiFailure),
) -> Context {
  mattermost_support.with_mattermost(
    hub,
    [person.channel],
    [],
    fn(channel, text) {
      process.send(hub.sent, mattermost_support.Sent(channel, text))
      reply
    },
  )
}

/// Asks, answers the card in the chat and gives the next engine of the turn.
fn decided(
  hub: Hub,
  person: Person,
  context: Context,
  text: String,
  turn: Turn,
  decision: String,
) -> Turn {
  assert call(context, turn, "c1", arguments) == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  mattermost_support.pass(hub, person, [])
  let assert [card] = mattermost_support.said(hub, person)
  assert string.contains(card, message)
  let assert Ok(#(_, rest)) = string.split_once(card, "`" <> decision <> " ")
  let assert Ok(#(code, _)) = string.split_once(rest, "`")
  mattermost_support.pass(hub, person, [
    mattermost_support.post(person, decision <> " " <> code),
  ])
  let _ = mattermost_support.said(hub, person)
  mattermost_support.claim(mattermost_support.Hub(..hub, context:), text)
}

pub fn the_message_goes_once_after_a_yes_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = chat(hub, person, Ok(Nil))
  let #(text, turn) = started(hub, person, context)
  let next = decided(hub, person, context, text, turn, "approve")
  let answer = fn() {
    send_support.content(call(context, next, "c1", arguments))
  }
  assert answer() == "sent to the chat of your person"
  // The record answers, also with the chat no longer linked.
  let assert Ok(Nil) = mattermost.unlink(hub.store, person.id)
  assert answer() == "sent to the chat of your person"
  assert mattermost_support.said(hub, person)
    == [mattermost.code_block(mattermost.on_mattermost, message)]
}

/// A question of the version with one chat named its channel alone. It keeps
/// that chat and can still be answered.
pub fn a_question_from_before_the_upgrade_goes_to_its_chat_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = chat(hub, person, Ok(Nil))
  let #(text, turn) = started(hub, person, context)
  assert call(context, turn, "c1", arguments) == send_support.waiting
  asked_before_the_upgrade(context, turn, person.channel.id)
  let assert #(200, _) = send_support.wait(context, turn)
  mattermost_support.pass(hub, person, [])
  let assert [card] = mattermost_support.said(hub, person)
  let assert Ok(#(_, rest)) = string.split_once(card, "`approve ")
  let assert Ok(#(code, _)) = string.split_once(rest, "`")
  mattermost_support.pass(hub, person, [
    mattermost_support.post(person, "approve " <> code),
  ])
  let _ = mattermost_support.said(hub, person)
  let next =
    mattermost_support.claim(mattermost_support.Hub(..hub, context:), text)
  assert send_support.content(call(context, next, "c1", arguments))
    == "sent to the chat of your person"
  assert mattermost_support.said(hub, person)
    == [mattermost.code_block(mattermost.on_mattermost, message)]
}

/// A question whose chat is gone goes to no other.
pub fn a_question_for_a_chat_that_is_gone_sends_nothing_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = chat(hub, person, Ok(Nil))
  let #(text, turn) = started(hub, person, context)
  assert call(context, turn, "c1", arguments) == send_support.waiting
  asked_before_the_upgrade(context, turn, "a-channel-of-before")
  let assert #(200, _) = send_support.wait(context, turn)
  mattermost_support.pass(hub, person, [])
  let assert [card] = mattermost_support.said(hub, person)
  let assert Ok(#(_, rest)) = string.split_once(card, "`approve ")
  let assert Ok(#(code, _)) = string.split_once(rest, "`")
  mattermost_support.pass(hub, person, [
    mattermost_support.post(person, "approve " <> code),
  ])
  let _ = mattermost_support.said(hub, person)
  let next =
    mattermost_support.claim(mattermost_support.Hub(..hub, context:), text)
  assert string.starts_with(
    send_support.content(call(context, next, "c1", arguments)),
    "not sent: the chat of this question",
  )
  assert mattermost_support.said(hub, person) == []
}

/// The same id of a channel in two chats, as a number can be: a question that
/// named the channel alone does not say which chat asked.
pub fn a_question_that_two_chats_match_goes_to_neither_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = chat(hub, person, Ok(Nil))
  let #(text, turn) = started(hub, person, context)
  assert call(context, turn, "c1", arguments) == send_support.waiting
  asked_before_the_upgrade(context, turn, person.channel.id)
  let assert #(200, _) = send_support.wait(context, turn)
  mattermost_support.pass(hub, person, [])
  let assert [card] = mattermost_support.said(hub, person)
  let assert Ok(#(_, rest)) = string.split_once(card, "`approve ")
  let assert Ok(#(code, _)) = string.split_once(rest, "`")
  mattermost_support.pass(hub, person, [
    mattermost_support.post(person, "approve " <> code),
  ])
  let _ = mattermost_support.said(hub, person)
  let next =
    mattermost_support.claim(mattermost_support.Hub(..hub, context:), text)
  // Another chat has the person in a channel of that very id.
  let other = other_chat(hub, context, person)
  assert string.starts_with(
    send_support.content(call(other, next, "c1", arguments)),
    "not sent: the chat of this question",
  )
  assert mattermost_support.said(hub, person) == []
}

/// `context` with Telegram too, where the person wrote from a chat of that id.
fn other_chat(hub: Hub, context: Context, person: Person) -> Context {
  let api =
    mattermost.telegram(
      hub.database,
      api: "http://telegram.invalid",
      token: "1:abc",
    )
  let store = mattermost.postgres(hub.database, api.surface)
  let account = support.fresh("account")
  let assert Ok(code) = mattermost.issue_code(store, person.id)
  let assert Ok(Some(_)) = mattermost.link(store, code, account)
  let assert Ok(_) =
    pog.query(
      "insert into mattermost.post (surface, post_id, channel_id, mattermost_user_id) values ('telegram', $1, $2, $3)",
    )
    |> pog.parameter(pog.text(support.fresh("post")))
    |> pog.parameter(pog.text(person.channel.id))
    |> pog.parameter(pog.text(account))
    |> pog.execute(hub.database)
  Context(
    ..context,
    chats: list.append(context.chats, [Mattermost(store, api)]),
  )
}

fn asked_before_the_upgrade(
  context: Context,
  turn: Turn,
  channel: String,
) -> Nil {
  let id = send_record.request_id(turn.id, "c1")
  let bound =
    approval_target.bind(arguments, approval_target.fingerprint(channel))
  // The digest of a question, as `packages/approvals` writes it.
  let digest =
    [turn.id, "chat_message", bound]
    |> list.map(fn(part) {
      let bytes = bit_array.byte_size(bit_array.from_string(part))
      int.to_string(bytes) <> ":" <> part
    })
    |> string.concat
    |> bit_array.from_string
    |> crypto.hash(crypto.Sha256, _)
    |> bit_array.base16_encode
    |> string.lowercase
  let digest = "sha256:" <> digest
  let assert Ok(pog.Returned(count: 1, ..)) =
    pog.query(
      "update approvals.request set arguments = $2, action_digest = $3 "
      <> "where request_id = $1",
    )
    |> pog.parameter(pog.text(id))
    |> pog.parameter(pog.text(bound))
    |> pog.parameter(pog.text(digest))
    |> pog.execute(context.database)
  Nil
}

pub fn a_no_sends_nothing_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = chat(hub, person, Ok(Nil))
  let #(text, turn) = started(hub, person, context)
  let next = decided(hub, person, context, text, turn, "deny")
  assert send_support.content(call(context, next, "c1", arguments))
    == "not sent: the person denied this call"
  assert mattermost_support.said(hub, person) == []
}

pub fn a_message_that_may_have_arrived_is_not_sent_again_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = chat(hub, person, Error(mattermost.refused(500)))
  let #(text, turn) = started(hub, person, context)
  let next = decided(hub, person, context, text, turn, "approve")
  let unknown = fn() {
    send_support.content(call(context, next, "c1", arguments))
    |> string.starts_with("outcome unknown")
  }
  assert unknown()
  assert unknown()
  assert list.length(mattermost_support.said(hub, person)) == 1
}

/// The chat said no, or there was no connection: the model may tell the person.
pub fn a_message_that_surely_failed_is_not_sent_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = chat(hub, person, Error(mattermost.refused(403)))
  let #(text, turn) = started(hub, person, context)
  let next = decided(hub, person, context, text, turn, "approve")
  let answer = fn() {
    send_support.content(call(context, next, "c1", arguments))
  }
  let refused = "not sent: the chat refused the message or was not reached"
  assert answer() == refused
  assert answer() == refused
  assert list.length(mattermost_support.said(hub, person)) == 1
}

pub fn other_arguments_and_no_chat_send_nothing_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = chat(hub, person, Ok(Nil))
  let #(_, turn) = started(hub, person, context)
  assert string.starts_with(
    send_support.content(call(context, turn, "c1", "{\"to\":\"someone\"}")),
    "not sent: ",
  )
  let without = Context(..context, chats: hub.context.chats)
  assert send_support.content(call(without, turn, "c2", arguments))
    == "not sent: your person has linked no chat account"
  assert mattermost_support.said(hub, person) == []
}

pub fn a_text_that_no_service_takes_is_not_asked_about_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let context = chat(hub, person, Ok(Nil))
  let #(_, turn) = started(hub, person, context)
  // Backticks make the fence of the code block as long as the text.
  let ask = fn(id, text) {
    let long = json.to_string(json.object([#("text", json.string(text))]))
    send_support.content(call(context, turn, id, long))
  }
  let refused = "not sent: the text is too long"
  assert string.starts_with(ask("c1", string.repeat("a", 16_000)), refused)
  assert string.starts_with(ask("c2", string.repeat("`", 100_000)), refused)
  assert mattermost_support.said(hub, person) == []
}
