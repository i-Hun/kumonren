//// A hub with a synthetic Mattermost: the posts that the bot reads and the
//// messages that it sends.

import approvals
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import hub/approval_api
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/poller
import hub/model_choice_test
import hub/send_support
import hub/support
import mattermost
import people
import pog
import sessions
import wisp/simulate

pub const bot = "bot0000000000000000000000000"

pub type Sent {
  Sent(channel: String, text: String)
}

pub type Hub {
  Hub(
    context: Context,
    store: mattermost.Store,
    database: pog.Connection,
    sent: Subject(Sent),
    reads: Subject(String),
  )
}

/// One person with a direct channel to the bot.
pub type Person {
  Person(id: String, account: String, channel: mattermost.Channel)
}

pub fn hub(run: fn(Hub) -> Nil) -> Nil {
  use sent <- send_support.hub(Ok("delivered"))
  // A poller stopped in the middle of a pass holds it for a minute, and no
  // later test would get its turn.
  let assert Ok(_) =
    pog.query("delete from mattermost.pass") |> pog.execute(sent.database)
  let store = mattermost.postgres(sent.database, mattermost.on_mattermost)
  run(Hub(
    context: Context(
      ..sent.context,
      is_active: fn(_) { Ok(True) },
      may_start: fn(_) { Ok(people.MayStart) },
    ),
    store:,
    database: sent.database,
    sent: process.new_subject(),
    reads: process.new_subject(),
  ))
}

pub fn with_models(hub: Hub) -> Hub {
  let configured =
    context.build(hub.database, model_choice_test.settings(), None)
  let context =
    Context(
      ..hub.context,
      additional_models: configured.additional_models,
      accept_message: configured.accept_message,
      accept_with_choice: configured.accept_with_choice,
    )
  Hub(..hub, context:)
}

pub fn person() -> Person {
  let id = support.fresh("person")
  let account = support.fresh("account")
  let channel =
    mattermost.Channel(
      id: support.fresh("channel"),
      kind: "D",
      name: account <> "__" <> bot,
      last_post_at: 9_000_000_000_000,
    )
  Person(id:, account:, channel:)
}

/// An admitted person, already linked. Approval checks the stored person.
pub fn linked(hub: Hub) -> Person {
  let person = company_people.someone(hub.database, "Mattermost user")
  linked_to(hub, person.id)
}

pub fn linked_to(hub: Hub, person_id: String) -> Person {
  let person = Person(..person(), id: person_id)
  link(hub, person.account, person.id)
  person
}

pub fn link(hub: Hub, account: String, person_id: String) -> Nil {
  let assert Ok(code) = mattermost.issue_code(hub.store, person_id)
  let assert Ok(Some(_)) = mattermost.link(hub.store, code, account)
  Nil
}

pub fn post(person: Person, text: String) -> mattermost.Post {
  mattermost.Post(
    id: support.fresh("post"),
    user_id: person.account,
    message: text,
    kind: "",
    // Far ahead, so that the floor of a restore in another test is below.
    create_at: 9_000_000_000_000,
    delete_at: 0,
    files: [],
  )
}

/// The context with a Mattermost that has these channels and posts.
pub fn with_mattermost(
  hub: Hub,
  channels: List(mattermost.Channel),
  posts: List(#(String, mattermost.Post)),
  send: fn(String, String) -> Result(Nil, mattermost.ApiFailure),
) -> Context {
  let api =
    mattermost.Api(
      surface: mattermost.on_mattermost,
      me: fn() { Ok(bot) },
      channels: fn() { Ok(channels) },
      posts: fn(channel, _) {
        process.send(hub.reads, channel)
        Ok(list.key_filter(posts, channel))
      },
      send: fn(channel, text, _) { send(channel, text) },
      file: fn(_) { Ok(None) },
      upload: fn(_, _, _) { Error(mattermost.refused(501)) },
    )
  Context(..hub.context, chats: [Mattermost(store: hub.store, api:)])
}

/// One pass of a new poller, which is what a restart gives.
pub fn pass(hub: Hub, person: Person, posts: List(mattermost.Post)) -> Nil {
  let send = fn(channel, text) {
    process.send(hub.sent, Sent(channel, text))
    Ok(Nil)
  }
  let found = list.map(posts, fn(post) { #(person.channel.id, post) })
  poller.pass(with_mattermost(hub, [newer(person.channel)], found, send))
}

/// The channel as Mattermost lists it after something new: it is read again.
pub fn newer(channel: mattermost.Channel) -> mattermost.Channel {
  let #(seconds, nanoseconds) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let last_post_at = seconds * 1_000_000 + nanoseconds / 1000
  mattermost.Channel(..channel, last_post_at:)
}

/// What the bot said in the channel of this person since the last look. Posts
/// that other tests left waiting go to their own channels.
pub fn said(hub: Hub, person: Person) -> List(String) {
  drain(hub.sent)
  |> list.filter(fn(sent) { sent.channel == person.channel.id })
  |> list.map(fn(sent) { sent.text })
}

pub fn drain(subject: Subject(a)) -> List(a) {
  case process.receive(subject, within: 0) {
    Ok(value) -> [value, ..drain(subject)]
    Error(Nil) -> []
  }
}

/// The question that waits now.
pub fn open_card(hub: Hub, turn_id: String) -> approvals.Question {
  let assert Ok(Some(question)) = approvals.open_question(hub.database, turn_id)
  question
}

/// The answer of the web to the same question.
pub fn answer_web(
  hub: Hub,
  person_id: String,
  session_id: String,
  turn_id: String,
  question: approvals.Question,
  decision: String,
) -> #(Int, String) {
  let to =
    approval_api.Answer(person_id, session_id, turn_id, question.request_id)
  let request =
    simulate.request(http.Post, "/")
    |> simulate.json_body(
      json.object([
        #("decision", json.string(decision)),
        #("action_digest", json.string(question.action_digest)),
      ]),
    )
  let response = approval_api.answer(request, hub.context, to)
  #(response.status, simulate.read_body(response))
}

/// The conversation that the posts of this person open.
pub fn session(hub: Hub, person: Person) -> String {
  let assert Ok(id) =
    hub.context.conversations.open(
      person.id,
      "mattermost",
      support.fresh("unused"),
    )
  id
}

pub fn entries(hub: Hub, person: Person) -> List(sessions.Entry) {
  let read = sessions.read_session(hub.context.turns, session(hub, person))
  case read == Error(sessions.UnknownSession) {
    True -> []
    False -> {
      let assert Ok(entries) = read
      entries
    }
  }
}

/// The engine takes the turn of this message.
pub fn claim(hub: Hub, text: String) -> support.Turn {
  let #(key, body) = support.claim_until(hub.context, text, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key: key,
  )
}

/// The engine answers.
pub fn finish(hub: Hub, turn: support.Turn) -> Nil {
  let assert Ok(_) =
    sessions.complete_turn(
      hub.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: "{\"text\":\"the answer\"}",
      private_draft: "the draft",
    )
  Nil
}
