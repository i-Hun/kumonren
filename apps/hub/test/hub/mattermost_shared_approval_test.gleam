//// The yes of the sender before a shared turn writes a card.

import ffi
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost_shared_support.{type Shared, Shared} as chat
import hub/mattermost_support.{type Person}
import hub/shared_chats_api
import hub/slack_stand_in.{Called}
import hub/support.{type Turn}
import hub/telegram_stand_in.{Written}
import mattermost
import mattermost_notice
import mattermost_rooms as rooms
import people
import pog
import rights
import sessions
import tasks
import wisp/simulate

fn opt_in(shared: Shared) -> Nil {
  let assert Ok(True) =
    rooms.set_approval(shared.hub.database, shared.room.id, True)
  Nil
}

fn create_card(shared: Shared, turn: Turn, title: String) -> String {
  let arguments =
    json.object([
      #("title", json.string(title)),
      #("description", json.string("It breaks on Safari.")),
    ])
    |> json.to_string
  let #(status, body) =
    support.call(
      shared.hub.context,
      turn,
      turn.token,
      "send",
      support.fresh("key"),
      [
        #("call_id", json.string(support.fresh("call"))),
        #("tool", json.string("create_card")),
        #("arguments", json.string(arguments)),
      ],
    )
  assert status == 200
  body
}

fn cards(shared: Shared, title: String) -> Int {
  let assert Ok(found) =
    tasks.list(shared.hub.context.tasks, "team/" <> shared.team)
  list.count(found, fn(task) { task.title == title })
}

/// A mention that the model answers with a card, up to before its reply.
fn proposed(shared: Shared, person: Person) -> #(rooms.Post, Turn, String) {
  let marker = support.fresh("marker")
  let post = chat.post(person, "", "@kumonren make a card " <> marker)
  chat.pass(shared, [post])
  let #(turn, _) = chat.claim(shared, marker)
  let title = support.fresh("Fix the login")
  let said = create_card(shared, turn, title)
  assert string.contains(said, "not created")
  assert cards(shared, title) == 0
  #(post, turn, title)
}

/// The same, with the reply in the thread.
fn shown(shared: Shared, person: Person) -> #(rooms.Post, String, String) {
  let #(post, turn, title) = proposed(shared, person)
  mattermost_support.finish(shared.hub, turn)
  chat.pass(shared, [post])
  let assert [_, #(_, card)] = chat.sent(shared)
  #(post, title, card)
}

fn say(
  shared: Shared,
  person: Person,
  root: String,
  text: String,
) -> #(rooms.Post, List(String)) {
  let post = chat.post(person, root, "@kumonren " <> text)
  chat.pass(shared, [post])
  #(post, list.map(chat.sent(shared), fn(sent) { sent.1 }))
}

fn said(shared: Shared, person: Person, root: String) -> Int {
  list.length(chat.entries(shared, person, root))
}

pub fn the_reply_shows_the_card_and_the_senders_yes_creates_it_once_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  let #(post, title, reply) = shown(shared, person)
  assert string.contains(reply, title)
  assert string.contains(reply, "It breaks on Safari.")
  assert string.contains(reply, "`@kumonren yes`")
  assert string.contains(reply, "`@kumonren no`")
  let #(yes, replies) = say(shared, person, post.id, " YES ")
  let assert [told] = replies
  assert string.contains(told, "Card created")
  assert cards(shared, title) == 1
  chat.pass(shared, [yes])
  assert chat.sent(shared) == []
  assert cards(shared, title) == 1
  assert said(shared, person, post.id) == 1
  // With nothing waiting, yes is an ordinary message.
  let #(_, replies) = say(shared, person, post.id, "yes")
  assert replies == []
  assert said(shared, person, post.id) == 2
  assert cards(shared, title) == 1
}

pub fn only_the_sender_in_that_thread_can_answer_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  let other = chat.person(shared, True)
  let #(post, title, _) = shown(shared, person)
  let #(_, replies) = say(shared, other, post.id, "yes")
  assert replies == []
  assert said(shared, other, post.id) == 1
  let elsewhere = chat.post(person, "", "@kumonren yes")
  chat.pass(shared, [elsewhere])
  assert said(shared, person, elsewhere.id) == 1
  let stranger = mattermost_support.person()
  let _ = say(shared, stranger, post.id, "yes")
  assert cards(shared, title) == 0
  let _ = say(shared, person, post.id, "да")
  assert cards(shared, title) == 1
}

pub fn no_or_another_mention_drops_the_card_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  use #(word, told) <- list.each([
    #("нет", "no card was created"),
    #("something else", ""),
  ])
  let #(post, title, _) = shown(shared, person)
  let #(_, replies) = say(shared, person, post.id, word)
  assert string.contains(string.concat(replies), told)
  let _ = say(shared, person, post.id, "yes")
  assert cards(shared, title) == 0
}

pub fn a_late_yes_says_that_the_card_expired_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  let #(post, title, _) = shown(shared, person)
  let assert Ok(_) =
    pog.query(
      "update mattermost.pending_card"
      <> " set made_at = made_at - interval '61 minutes' where session_id = $1",
    )
    |> pog.parameter(pog.text(chat.session(shared, person, post.id)))
    |> pog.execute(shared.hub.database)
  let #(_, replies) = say(shared, person, post.id, "yes")
  assert string.contains(string.concat(replies), "expired")
  assert cards(shared, title) == 0
}

pub fn a_yes_before_the_card_is_shown_creates_nothing_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  let #(post, _, title) = proposed(shared, person)
  let _ = say(shared, person, post.id, "yes")
  assert cards(shared, title) == 0
}

pub fn a_person_who_left_the_team_gets_no_card_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  let #(post, title, _) = shown(shared, person)
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(shared.hub.database),
      scope: "team/" <> shared.team,
      member: person.id,
      role: None,
      seen: 1,
      person: shared.admin,
    )
  let #(_, replies) = say(shared, person, post.id, "yes")
  assert string.contains(string.concat(replies), "No card")
  assert cards(shared, title) == 0
}

pub fn another_team_of_the_channel_gets_no_card_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  let #(post, title, _) = shown(shared, person)
  let db = shared.hub.database
  let team = company_people.team_of(db, shared.admin, person.id)
  let assert Ok(True) = rooms.allow(db, shared.room.id, Some(team))
  let _ = say(shared, person, post.id, "yes")
  assert cards(shared, title) == 0
  assert cards(Shared(..shared, team:), title) == 0
}

pub fn turning_the_setting_off_voids_the_card_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  let #(post, title, _) = shown(shared, person)
  let db = shared.hub.database
  let assert Ok(True) = rooms.set_approval(db, shared.room.id, False)
  opt_in(shared)
  let _ = say(shared, person, post.id, "yes")
  assert cards(shared, title) == 0
}

pub fn only_an_administrator_asks_for_a_yes_and_disallow_resets_it_test() -> Nil {
  use shared <- chat.shared
  let context = chat.context(shared, [])
  let put = fn(person) {
    let body =
      json.object([
        #("allowed", json.bool(True)),
        #("approval", json.bool(True)),
      ])
    shared_chats_api.put_channel(
      simulate.request(http.Put, "/") |> simulate.json_body(body),
      context,
      people.Person(..people.local_user, id: person),
      [shared.room.id],
    ).status
  }
  let approval = fn() {
    let assert Ok(Some(open)) = rooms.open(shared.hub.database, shared.room.id)
    open.approval
  }
  assert put(chat.person(shared, True).id) == 403
  assert !approval()
  assert put(shared.admin) == 204
  assert approval()
  let assert Ok(True) = rooms.disallow(shared.hub.database, shared.room.id)
  let assert Ok(True) = rooms.allow(shared.hub.database, shared.room.id, None)
  assert !approval()
}

/// The turn of this request, answered after it asked for a card.
fn propose_and_finish(shared: Shared, marker: String) -> String {
  let #(turn, _) = chat.claim(shared, marker)
  let title = support.fresh("Fix the login")
  let _ = create_card(shared, turn, title)
  mattermost_support.finish(shared.hub, turn)
  title
}

fn slack_frame(
  shared: Shared,
  user: String,
  ts: String,
  thread: String,
  text: String,
) -> String {
  let event = [
    #("type", json.string("message")),
    #("channel_type", json.string("channel")),
    #("channel", json.string(shared.room.id)),
    #("user", json.string(user)),
    #("ts", json.string(ts)),
    #("text", json.string("<@UBOT> " <> text)),
  ]
  let event = case thread == ts {
    True -> event
    False -> [#("thread_ts", json.string(thread)), ..event]
  }
  json.object([
    #("type", json.string("events_api")),
    #("envelope_id", json.string(ts)),
    #("payload", json.object([#("event", json.object(event))])),
  ])
  |> json.to_string
}

pub fn slack_takes_the_yes_of_the_sender_test() -> Nil {
  use shared <- chat.shared_on(mattermost.on_slack)
  let id = string.replace(shared.room.id, "-", "")
  let room = mattermost.Channel(..shared.room, id:)
  let shared = Shared(..shared, room:)
  let db = shared.hub.database
  let assert Ok(Nil) =
    rooms.see(db, mattermost.on_slack, [rooms.Listed(id, id, False)])
  let assert Ok(True) = rooms.allow(db, id, Some(shared.team))
  opt_in(shared)
  let person = chat.person(shared, True)
  let channels = fn(_) {
    [
      #(
        "channels",
        json.preprocessed_array([
          json.object([
            #("id", json.string(id)),
            #("name", json.string(id)),
            #("is_private", json.bool(False)),
          ]),
        ]),
      ),
    ]
  }
  let replies = fn(_) { [#("messages", json.preprocessed_array([]))] }
  use stand <- slack_stand_in.run_with_rooms(channels, replies)
  let url = stand.url <> "/api"
  let token = slack_stand_in.bot_token
  let api =
    mattermost.slack_at(db, api: url, files: stand.url <> "/files/", token:)
  let context =
    Context(
      ..shared.hub.context,
      chats: [Mattermost(mattermost.postgres(db, api.surface), api)],
      pushed_rooms: [rooms.Slack(url, token)],
    )
  let root = "9000000000.000001"
  let marker = support.fresh("marker")
  let assert Ok(_) =
    mattermost.slack_receive(
      db,
      slack_frame(shared, person.account, root, root, marker),
    )
  poller.pass(context)
  let title = propose_and_finish(shared, marker)
  poller.pass(context)
  let assert Ok(_) =
    mattermost.slack_receive(
      db,
      slack_frame(shared, person.account, "9000000000.000002", root, "yes"),
    )
  poller.pass(context)
  assert cards(shared, title) == 1
  assert list.any(mattermost_support.drain(stand.seen), fn(event) {
    case event {
      Called(_, body:, ..) -> string.contains(body, "Card created")
      slack_stand_in.Connected(_) | slack_stand_in.Acknowledged(_) -> False
    }
  })
}

fn telegram_message(
  stand: telegram_stand_in.Stand,
  group: Int,
  account: String,
  number: Int,
  text: String,
  reply_to: List(#(String, json.Json)),
) -> Nil {
  let assert Ok(sender) = int.parse(account)
  let message =
    json.object(list.append(
      [
        #(
          "chat",
          json.object([
            #("id", json.int(group)),
            #("type", json.string("supergroup")),
            #("title", json.string("A group")),
          ]),
        ),
        #("message_id", json.int(number)),
        #("date", json.int(stand.date)),
        #(
          "from",
          json.object([
            #("id", json.int(sender)),
            #("is_bot", json.bool(False)),
            #("first_name", json.string("User")),
          ]),
        ),
        #("text", json.string("@kumonren " <> text)),
        #(
          "entities",
          json.preprocessed_array([
            json.object([
              #("type", json.string("mention")),
              #("offset", json.int(0)),
              #("length", json.int(9)),
            ]),
          ]),
        ),
      ],
      reply_to,
    ))
  process.send(
    stand.updates,
    Written(
      number,
      json.object([
        #("update_id", json.int(number)),
        #("message", message),
      ]),
    ),
  )
}

fn telegram_pass(
  shared: Shared,
  stand: telegram_stand_in.Stand,
  context: Context,
  offset: Int,
) -> List(String) {
  let assert Ok(_) =
    mattermost.telegram_poll(
      shared.hub.database,
      stand.url,
      telegram_stand_in.token,
      offset,
      0,
    )
  poller.pass(context)
  mattermost_support.drain(stand.seen)
  |> list.map(fn(event) { event.body })
}

pub fn telegram_takes_the_yes_that_replies_to_the_card_test() -> Nil {
  use shared <- chat.shared_on(mattermost.on_telegram)
  use stand <- telegram_stand_in.run
  let assert Ok(number) =
    support.fresh("n")
    |> string.to_graphemes
    |> list.filter(string.contains("0123456789", _))
    |> string.concat
    |> string.slice(0, 14)
    |> int.parse
  let group = -100_000_000_000_000 - number
  let id = int.to_string(group)
  let room = mattermost.Channel(..shared.room, id:)
  let shared = Shared(..shared, room:)
  let db = shared.hub.database
  let assert Ok(Nil) =
    rooms.see(db, mattermost.on_telegram, [rooms.Listed(id, id, False)])
  let assert Ok(True) = rooms.allow(db, id, Some(shared.team))
  opt_in(shared)
  let account = int.to_string(number + 1)
  let someone = company_people.someone(db, "Telegram member").id
  mattermost_support.link(shared.hub, account, someone)
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(db),
      scope: "team/" <> shared.team,
      member: someone,
      role: Some(rights.Member),
      seen: 0,
      person: shared.admin,
    )
  let api =
    mattermost.telegram(db, api: stand.url, token: telegram_stand_in.token)
  let context =
    Context(
      ..shared.hub.context,
      chats: [Mattermost(mattermost.postgres(db, api.surface), api)],
      pushed_rooms: [rooms.Telegram],
    )
  let marker = support.fresh("marker")
  telegram_message(stand, group, account, 7, marker, [])
  let _ = telegram_pass(shared, stand, context, 0)
  let title = propose_and_finish(shared, marker)
  poller.pass(context)
  let _ = mattermost_support.drain(stand.seen)
  let card =
    json.object([
      #(
        "chat",
        json.object([
          #("id", json.int(group)),
          #("type", json.string("supergroup")),
        ]),
      ),
      #("message_id", json.int(telegram_stand_in.first_sent)),
      #("date", json.int(stand.date)),
      #("text", json.string("the card")),
    ])
  telegram_message(stand, group, account, 8, "yes", [
    #("reply_to_message", card),
  ])
  let sent = telegram_pass(shared, stand, context, 8)
  assert cards(shared, title) == 1
  assert list.any(sent, string.contains(_, "Card created"))
}

/// A pass whose chat fails every send with this.
fn failing_pass(
  shared: Shared,
  posts: List(rooms.Post),
  failure: mattermost.ApiFailure,
) -> Nil {
  let context = chat.context(shared, posts)
  let assert [Mattermost(store:, api:)] = context.chats
  let api = mattermost.Api(..api, send: fn(_, _, _) { Error(failure) })
  poller.pass(Context(..context, chats: [Mattermost(store:, api:)]))
}

/// A card that the model proposes, whose reply the chat does not accept.
fn not_accepted(
  shared: Shared,
  person: Person,
  root: String,
  failure: mattermost.ApiFailure,
) -> #(rooms.Post, String) {
  let marker = support.fresh("marker")
  let post = chat.post(person, root, "@kumonren again " <> marker)
  chat.pass(shared, [post])
  let title = propose_and_finish(shared, marker)
  failing_pass(shared, [post], failure)
  let _ = chat.sent(shared)
  #(post, title)
}

pub fn a_card_that_the_chat_did_not_accept_cannot_be_answered_test() -> Nil {
  use failure <- list.each([
    mattermost.refused(429),
    mattermost_notice.no_reply(ffi.HttpBroken),
  ])
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  let #(post, first, _) = shown(shared, person)
  let #(asked, second) = not_accepted(shared, person, post.id, failure)
  let yes = chat.post(person, post.id, "@kumonren yes")
  failing_pass(shared, [asked, yes], failure)
  assert cards(shared, first) == 0
  assert cards(shared, second) == 0
}

pub fn a_yes_written_before_the_card_was_shown_creates_nothing_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  let #(post, first, _) = shown(shared, person)
  let assert Ok(pog.Returned(rows: [written], ..)) =
    pog.query("select (extract(epoch from clock_timestamp()) * 1000)::bigint")
    |> pog.returning(decode.at([0], decode.int))
    |> pog.execute(shared.hub.database)
  process.sleep(20)
  let marker = support.fresh("marker")
  let again = chat.post(person, post.id, "@kumonren another " <> marker)
  chat.pass(shared, [again])
  let second = propose_and_finish(shared, marker)
  chat.pass(shared, [again])
  let _ = chat.sent(shared)
  let old =
    rooms.Post(
      ..chat.post(person, post.id, "@kumonren yes"),
      create_at: written,
    )
  chat.pass(shared, [old])
  assert cards(shared, first) == 0
  assert cards(shared, second) == 0
  let _ = say(shared, person, post.id, "yes")
  assert cards(shared, second) == 1
}

pub fn punctuation_after_the_word_is_no_other_message_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  use #(word, made) <- list.each([
    #("yes.", 1),
    #("Yes!", 1),
    #("да!!", 1),
    #("no.", 0),
  ])
  let #(post, title, _) = shown(shared, person)
  let #(_, replies) = say(shared, person, post.id, word)
  assert replies != []
  assert cards(shared, title) == made
}

pub fn a_stopped_or_failed_turn_offers_no_card_test() -> Nil {
  use shared <- chat.shared
  opt_in(shared)
  let person = chat.person(shared, True)
  let #(post, turn, title) = proposed(shared, person)
  let assert Ok(_) =
    sessions.fail_turn(
      shared.hub.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      code: "budget_exhausted",
    )
  chat.pass(shared, [post])
  let assert [#(_, reply)] = chat.sent(shared)
  assert !string.contains(reply, title)
  let _ = say(shared, person, post.id, "yes")
  assert cards(shared, title) == 0
}
