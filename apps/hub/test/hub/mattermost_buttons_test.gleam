//// Buttons that answer a confirmation, and two chats of one hub.

import approvals
import autonomy_store
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/approval_api
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/confirm
import hub/mattermost/home
import hub/mattermost/poller
import hub/mattermost/recipient.{Recipient}
import hub/mattermost_support.{type Hub, type Person}
import hub/run_delivery
import hub/send_support
import hub/support.{type Turn}
import mattermost.{Button}
import mattermost_press
import people
import person_autonomy
import triggers
import wisp/simulate

type Shown {
  Shown(channel: String, text: String, buttons: List(#(String, String)))
}

/// A bot of this chat that brings these posts of one person and tells what it
/// shows.
fn bot(
  hub: Hub,
  surface: mattermost.Surface,
  person: Person,
  posts: List(mattermost.Post),
  shown: Subject(Shown),
) -> context.Mattermost {
  let context =
    mattermost_support.with_mattermost(
      hub,
      [mattermost_support.newer(person.channel)],
      list.map(posts, fn(post) { #(person.channel.id, post) }),
      fn(_, _) { Ok(Nil) },
    )
  let assert [bot] = context.chats
  let api =
    mattermost.Api(..bot.api, surface:, send: fn(channel, text, files) {
      let buttons =
        list.filter_map(files, fn(file) {
          case file {
            Button(label:, value:) -> Ok(#(label, value))
            mattermost.Stored(..) | mattermost.Held(..) -> Error(Nil)
          }
        })
      process.send(shown, Shown(channel, text, buttons))
      Ok(Nil)
    })
  Mattermost(mattermost.postgres(hub.database, surface), api)
}

/// What the person sees in their channel after a pass with this post of them.
fn say(
  hub: Hub,
  surface: mattermost.Surface,
  person: Person,
  texts: List(String),
) -> List(Shown) {
  let shown = process.new_subject()
  let posts = list.map(texts, mattermost_support.post(person, _))
  let bot = bot(hub, surface, person, posts, shown)
  poller.pass(Context(..hub.context, chats: [bot]))
  mattermost_support.drain(shown)
  |> list.filter(fn(one) { one.channel == person.channel.id })
}

fn says(hub: Hub, person: Person, texts: List(String)) -> List(Shown) {
  say(hub, mattermost.on_mattermost, person, texts)
}

/// A question in the chat, and what its two buttons send.
fn asked(hub: Hub, person: Person) -> #(Turn, String, String) {
  let text = support.fresh("task")
  assert says(hub, person, [text]) == []
  let turn = mattermost_support.claim(hub, text)
  assert send_support.send(hub.context, turn, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [Shown(buttons: [approve, deny], ..)] = says(hub, person, [])
  assert approve.0 == "Approve" && deny.0 == "Deny"
  #(turn, approve.1, deny.1)
}

pub fn a_press_answers_exactly_the_call_that_was_shown_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let #(turn, approve, deny) = asked(hub, person)
  // The value of another call of the same beginning, or of another person.
  let assert Ok(#(code, seal)) = string.split_once(approve, ".")
  let forged = code <> "." <> string.repeat("0", string.length(seal))
  let assert [Shown(text: "No such confirmation.", ..)] =
    says(hub, person, [forged])
  assert mattermost_support.open_card(hub, turn.id).state == approvals.Open
  let assert [Shown(text: "Approved.", ..)] = says(hub, person, [approve])
  let assert [Shown(text: again, ..)] = says(hub, person, [deny])
  assert string.contains(again, "already answered")
}

pub fn only_the_person_who_got_the_buttons_can_press_them_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let #(turn, approve, _) = asked(hub, person)
  let other = mattermost_support.linked(hub)
  let assert [Shown(text: "No such confirmation.", ..)] =
    says(hub, other, [approve])
  // The same account on another chat is another account.
  let slack =
    Mattermost(
      mattermost.postgres(hub.database, mattermost.on_slack),
      mattermost.http("https://unused.example", ""),
    )
  let assert Ok(code) = mattermost.issue_code(slack.store, other.id)
  let assert Ok(Some(_)) = mattermost.link(slack.store, code, person.account)
  let assert [Shown(text: "No such confirmation.", ..)] =
    say(hub, mattermost.on_slack, person, [approve])
  // The account belongs to somebody else now.
  mattermost_support.link(hub, person.account, support.fresh("other"))
  let assert [Shown(text: "No such confirmation.", ..)] =
    says(hub, person, [approve])
  assert mattermost_support.open_card(hub, turn.id).state == approvals.Open
}

pub fn who_may_not_answer_here_gets_no_button_test() -> Nil {
  let question =
    approvals.Question(
      request_id: "send:123456789",
      turn_id: "turn",
      tool: "post",
      arguments: "to Jo",
      action_digest: "digest",
      state: approvals.Open,
      expires_at: "2026-12-05T13:04:57.123456Z",
    )
  let card = approval_api.Card(question, approval_api.OutcomesKnown, [], False)
  let labels = fn(card, person) {
    list.map(confirm.buttons(mattermost.on_slack, card, person), fn(button) {
      let assert Button(label:, value:) = button
      // The longest that a button of Telegram may send.
      assert string.length(value) <= 64
      label
    })
  }
  let jo = Recipient("jo", people.English)
  assert labels(card, jo) == ["Approve", "Deny"]
  assert labels(card, Recipient("jo", people.Russian))
    == ["Разрешить", "Отклонить"]
  assert labels(approval_api.Card(..card, waits_for: ["Sam"]), jo) == []
  assert labels(approval_api.Card(..card, private_review: True), jo) == ["Deny"]
  let long = string.repeat("a", mattermost.message_limit)
  let huge = approvals.Question(..question, arguments: long)
  assert labels(approval_api.Card(..card, question: huge), jo) == []
  // Another action, or another person: other buttons.
  let values = fn(card, person) {
    confirm.buttons(mattermost.on_slack, card, person)
  }
  let changed = approvals.Question(..question, action_digest: "other")
  assert values(card, jo)
    != values(approval_api.Card(..card, question: changed), jo)
  assert values(card, jo) != values(card, Recipient("sam", people.English))
}

pub fn mattermost_posts_a_press_to_the_hub_test() -> Nil {
  use hub <- mattermost_support.hub
  let context =
    Context(
      ..hub.context,
      presses: Some(mattermost_press.receive(
        hub.database,
        "token",
        fn(_, _) { Ok(Some("account")) },
        _,
      )),
    )
  let channel = support.fresh("channel")
  let send = fn(context: Context, seal) {
    simulate.request(http.Post, "/webhooks/mattermost")
    |> simulate.json_body(
      json.object([
        #("user_id", json.string("account")),
        #("channel_id", json.string(channel)),
        #("post_id", json.string(support.fresh("post"))),
        #(
          "context",
          json.object([
            #("value", json.string("deny a")),
            #("seal", json.string(seal)),
          ]),
        ),
      ]),
    )
    |> support.send(context, _)
  }
  let seal = mattermost_press.seal("token", channel, "deny a")
  assert send(context, "forged").0 == 401
  assert send(context, seal) == #(200, "{}")
  assert send(hub.context, seal).0 == 404
}

/// The person links an account on a second chat and writes there.
fn on_slack_too(hub: Hub, person: Person) -> Person {
  let store = mattermost.postgres(hub.database, mattermost.on_slack)
  let assert Ok(code) = mattermost.issue_code(store, person.id)
  let there =
    mattermost_support.Person(..mattermost_support.person(), id: person.id)
  let assert [Shown(text: linked, ..)] =
    say(hub, mattermost.on_slack, there, ["link " <> code])
  assert string.contains(linked, "This account is linked")
  there
}

pub fn two_chats_answer_the_same_person_each_in_its_own_place_test() -> Nil {
  use hub <- mattermost_support.hub
  let here = mattermost_support.linked(hub)
  let there = on_slack_too(hub, here)
  let #(first, second) = #(support.fresh("here"), support.fresh("there"))
  let shown = process.new_subject()
  let pass = fn(at_first, at_second) {
    let post = mattermost_support.post
    let chats = [
      bot(
        hub,
        mattermost.on_mattermost,
        here,
        list.map(at_first, post(here, _)),
        shown,
      ),
      bot(
        hub,
        mattermost.on_slack,
        there,
        list.map(at_second, post(there, _)),
        shown,
      ),
    ]
    poller.pass(Context(..hub.context, chats:))
    mattermost_support.drain(shown)
    |> list.filter(fn(one) {
      one.channel == here.channel.id || one.channel == there.channel.id
    })
  }
  assert pass([first], [second]) == []
  mattermost_support.finish(hub, mattermost_support.claim(hub, first))
  let assert [Shown(channel:, ..)] = pass([], [])
  assert channel == here.channel.id
  mattermost_support.finish(hub, mattermost_support.claim(hub, second))
  let assert [Shown(channel:, ..)] = pass([], [])
  assert channel == there.channel.id
  // What nobody asked for goes to the chat where they wrote last.
  let chats = [
    bot(hub, mattermost.on_mattermost, here, [], shown),
    bot(hub, mattermost.on_slack, there, [], shown),
  ]
  let context = Context(..hub.context, chats:)
  let assert Ok(Some(home.Home(channel:, ..))) = home.of(context, here.id)
  assert channel == there.channel.id
  assert says(hub, here, ["stop"]) != []
  let assert Ok(Some(home.Home(channel:, ..))) = home.of(context, here.id)
  assert channel == here.channel.id
  assert run_delivery.ready(context, here.id, triggers.chat) == Ok(Nil)
  // Without its bot a chat is no home.
  let only = Context(..context, chats: list.drop(chats, 1))
  let assert Ok(Some(home.Home(channel:, ..))) = home.of(only, here.id)
  assert channel == there.channel.id
  assert home.of(Context(..context, chats: []), here.id) == Ok(None)
}

pub fn a_yes_from_another_chat_sends_the_message_where_it_was_asked_for_test() -> Nil {
  use hub <- mattermost_support.hub
  let here = mattermost_support.linked(hub)
  let shown = process.new_subject()
  let there = on_slack_too(hub, here)
  // They wrote here last when the agent asks.
  let text = support.fresh("task")
  assert says(hub, here, [text]) == []
  let context =
    Context(..hub.context, chats: [
      bot(hub, mattermost.on_mattermost, here, [], shown),
      bot(hub, mattermost.on_slack, there, [], shown),
    ])
  let turn =
    mattermost_support.claim(mattermost_support.Hub(..hub, context:), text)
  let assert Ok(Nil) =
    autonomy_store.choose_mode(hub.database, here.id, person_autonomy.Limited)
  let call = fn(turn: Turn) {
    support.call(context, turn, turn.token, "send", "send", [
      #("call_id", json.string("c1")),
      #("tool", json.string("chat_message")),
      #("arguments", json.string("{\"text\":\"the build is green\"}")),
    ])
  }
  assert call(turn) == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  let assert [Shown(buttons: [approve, _], ..)] = says(hub, here, [])
  // Then they write on the other chat, and press the button here after that.
  assert say(hub, mattermost.on_slack, there, ["help"]) != []
  let assert [Shown(text: "Approved.", ..)] = says(hub, here, [approve.1])
  assert say(hub, mattermost.on_slack, there, ["help"]) != []
  let next =
    mattermost_support.claim(mattermost_support.Hub(..hub, context:), text)
  assert send_support.content(call(next)) == "sent to the chat of your person"
  let sent =
    mattermost_support.drain(shown)
    |> list.filter(fn(one) { string.contains(one.text, "the build is green") })
  let assert [Shown(channel:, ..)] = sent
  assert channel == here.channel.id
  let assert Ok(Nil) = mattermost.unlink(hub.store, here.id)
  Nil
}
