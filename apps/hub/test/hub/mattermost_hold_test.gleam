//// Posts of people whose browser is away: the provider decides whether they
//// start, wait or are turned away. The people are real, only the provider is a
//// stand-in.

import gleam/bit_array
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{Context}
import hub/mattermost/hold
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person, Hub, Sent}
import hub/support
import identity
import mattermost
import people
import sessions

/// How long the hub takes a word of this provider. Then a person counts as away
/// as they do after five minutes.
const fresh_seconds = 2

type Company {
  Company(hub: Hub, subject: String, asked: Subject(String))
}

fn company(run: fn(Company) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  run(Company(hub:, subject:, asked: process.new_subject()))
}

type Answer {
  Yes
  No
  Silence
}

fn provider(company: Company, answer: Answer) -> people.Provider {
  let word =
    people.Confirmed(
      subject: company.subject,
      name: "Ada",
      refresh_token: Some("r"),
    )
  company_people.provider(fresh_seconds, fn(_) { Ok(word) }, fn(subject) {
    process.send(company.asked, subject)
    case answer {
      Yes -> Ok(word)
      No -> Error(people.ProviderRefused("invalid_grant"))
      Silence -> Error(people.TryAgain("timeout"))
    }
  })
}

/// How often the provider was asked about Ada. The same pass can also ask about
/// people whose results other tests left waiting.
fn questions(company: Company) -> Int {
  mattermost_support.drain(company.asked)
  |> list.count(fn(subject) { subject == company.subject })
}

/// The hub while the provider answers like this.
fn while(company: Company, answer: Answer) -> Hub {
  let hub = company.hub
  let context = company_people.hub_of(hub.context, provider(company, answer))
  Hub(..hub, context:)
}

fn sign_in(company: Company) -> String {
  let attempt = people.new_attempt()
  let assert Ok(people.SignedIn(person:, ..)) =
    people.sign_in_company(
      company.hub.context.people,
      provider(company, Yes),
      attempt:,
      state: people.attempt_state(attempt),
      code: "code",
    )
  person.id
}

/// Ada signed in and gave a grant, long ago, and linked her account.
fn away(company: Company) -> Person {
  let id = sign_in(company)
  give_grant(company, id)
  let person = mattermost_support.linked_to(company.hub, id)
  time_passes()
  person
}

/// It also ends the pause after a silent provider, which is a minute for this
/// person and ten seconds for everybody else.
fn give_grant(company: Company, id: String) -> Nil {
  let background =
    people.background(company.hub.context.people, Some(provider(company, Yes)))
  let attempt = people.new_attempt()
  let state = people.attempt_state(attempt)
  let assert Ok(Nil) = background.keep_grant(id, attempt, state, "code")
  Nil
}

fn time_passes() -> Nil {
  process.sleep(fresh_seconds * 1000 + 100)
}

/// A pass with these posts, the last of them at `last` as Mattermost lists it.
fn pass(
  hub: Hub,
  person: Person,
  posts: List(mattermost.Post),
  last: Int,
) -> List(String) {
  let channel = mattermost.Channel(..person.channel, last_post_at: last)
  let posts = list.map(posts, fn(post) { #(channel.id, post) })
  poller.pass(
    mattermost_support.with_mattermost(hub, [channel], posts, fn(to, text) {
      process.send(hub.sent, Sent(to, text))
      Ok(Nil)
    }),
  )
  mattermost_support.said(hub, person)
}

const at = 9_000_000_000_000

fn texts(hub: Hub, person: Person) -> List(String) {
  let id = support.fresh("unused")
  let assert Ok(session) =
    hub.context.conversations.open(person.id, "mattermost", id)
  let read = sessions.read_session(hub.context.turns, session)
  case read == Error(sessions.UnknownSession) {
    True -> []
    False -> {
      let assert Ok(entries) = read
      list.map(entries, fn(entry) { entry.text })
    }
  }
}

pub fn a_message_starts_after_the_provider_confirms_test() -> Nil {
  use company <- company
  let ada = away(company)
  let hub = while(company, Yes)
  let hello = mattermost_support.post(ada, "hello")
  assert pass(hub, ada, [hello], at) == []
  assert questions(company) == 1
  assert texts(hub, ada) == ["hello"]
}

pub fn a_refusal_holds_the_message_and_stops_open_work_test() -> Nil {
  use company <- company
  let ada = away(company)
  let hub = while(company, Yes)
  support.drain(hub.context)
  let text = support.fresh("question")
  let first = mattermost_support.post(ada, text)
  assert pass(hub, ada, [first], at) == []
  let #(key, body) = support.claim_until(hub.context, text, 1000)
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key: key,
    )
  let step = fn(hub: Hub) {
    support.call(hub.context, turn, turn.token, "steering", "read", [])
  }
  assert step(hub).0 == 200

  time_passes()
  let hub = while(company, No)
  let next = mattermost_support.post(ada, "next")
  let assert [said] = pass(hub, ada, [first, next], at + 1)
  assert string.contains(said, "sign in once")
  assert step(hub) == #(409, "{\"error\":\"turn_stopped\"}")
  // The bot wrote, and later the person did too: it says nothing more.
  assert pass(hub, ada, [first, next], at + 2) == []
  let more = mattermost_support.post(ada, "more")
  assert pass(hub, ada, [first, next, more], at + 3) == []
  assert texts(hub, ada) == [text]
}

pub fn a_silent_provider_holds_the_message_until_it_answers_test() -> Nil {
  use company <- company
  let ada = away(company)
  let hub = while(company, Silence)
  let hello = mattermost_support.post(ada, "hello")
  let assert [said] = pass(hub, ada, [hello], at)
  assert string.contains(said, "does not answer")
  assert pass(hub, ada, [hello], at + 1) == []
  let more =
    mattermost.Post(..mattermost_support.post(ada, "more"), create_at: at + 1)
  assert pass(hub, ada, [more, hello], at + 2) == []
  assert texts(hub, ada) == []
  assert mattermost.is_handled(hub.store, hello.id) == Ok(False)
  let assert Ok(cursor) = mattermost.cursor(hub.store, ada.channel.id)
  assert cursor < at
  give_grant(company, ada.id)
  let hub = while(company, Yes)
  assert pass(hub, ada, [more, hello], at + 2) == []
  assert texts(hub, ada) == ["hello", "more"]
  assert mattermost.held(hub.store, ada.channel.id) == Ok(None)
}

/// An engine asks the provider about the same person: that is no silence.
pub fn while_somebody_else_asks_the_bot_says_nothing_test() -> Nil {
  use company <- company
  let ada = away(company)
  let hub = while(company, Yes)
  let begun = process.new_subject()
  let done = process.new_subject()
  let word =
    people.Confirmed(
      subject: company.subject,
      name: "Ada",
      refresh_token: Some("r2"),
    )
  let slow =
    company_people.provider(fresh_seconds, fn(_) { Ok(word) }, fn(_) {
      let go = process.new_subject()
      process.send(begun, go)
      let assert Ok(Nil) = process.receive(go, 5000)
      Ok(word)
    })
  let engine = company_people.hub_of(hub.context, slow)
  process.spawn(fn() { process.send(done, engine.is_active(ada.id)) })
  let assert Ok(go) = process.receive(begun, 5000)
  let hello = mattermost_support.post(ada, "hello")
  assert pass(hub, ada, [hello], at) == []
  assert mattermost.held(hub.store, ada.channel.id) == Ok(None)
  assert mattermost.is_handled(hub.store, hello.id) == Ok(False)
  assert texts(hub, ada) == []
  process.send(go, Nil)
  assert process.receive(done, 5000) == Ok(Ok(True))
  assert pass(hub, ada, [hello], at) == []
  assert pass(hub, ada, [hello], at) == []
  assert texts(hub, ada) == ["hello"]
  assert questions(company) == 0
}

pub fn a_message_that_waited_too_long_is_turned_away_test() -> Nil {
  use company <- company
  let ada = away(company)
  let hub = while(company, Silence)
  let hello = mattermost_support.post(ada, "hello")
  let assert [_] = pass(hub, ada, [hello], at)
  let later = fn(hub: Hub, seconds) {
    let clock = identity.clock(now: fn() { at / 1000 + seconds })
    Hub(..hub, context: Context(..hub.context, clock:))
  }
  assert pass(later(hub, 21_600), ada, [hello], at + 1) == []
  assert mattermost.is_handled(hub.store, hello.id) == Ok(False)
  let assert [said] = pass(later(hub, 21_601), ada, [hello], at + 1)
  assert string.contains(said, "was not started")
  // An answer that comes now does not start it any more.
  give_grant(company, ada.id)
  let hub = while(company, Yes)
  assert pass(hub, ada, [hello], at + 2) == []
  assert texts(hub, ada) == []
}

pub fn a_start_waits_six_hours_for_the_provider_test() -> Nil {
  assert !hold.is_too_late(1000, 1)
  assert !hold.is_too_late(1000, 21_601)
  assert hold.is_too_late(1000, 21_602)
}

pub fn a_person_who_never_signed_in_gets_the_same_message_started_test() -> Nil {
  use company <- company
  // Signed in under the hub of before a restore: for this one nobody has ever
  // vouched for them, and only the row and the link are there.
  let id = sign_in(company)
  let assert Ok(_) = people.sign_everyone_out(company.hub.db)
  let ada = mattermost_support.linked_to(company.hub, id)
  let hub = while(company, Yes)
  let hello = mattermost_support.post(ada, "hello")
  let assert [said] = pass(hub, ada, [hello], at)
  assert string.contains(said, "sign in once")
  assert string.contains(said, "need not send it again")
  assert pass(hub, ada, [hello], at + 1) == []
  assert texts(hub, ada) == []
  assert sign_in(company) == id
  assert pass(hub, ada, [hello], at + 1) == []
  assert pass(hub, ada, [hello], at + 1) == []
  assert texts(hub, ada) == ["hello"]
}

pub fn a_person_whom_an_administrator_closed_is_turned_away_test() -> Nil {
  use company <- company
  let ada = away(company)
  let hub = while(company, Yes)
  let assert Ok(Nil) = people.disable(hub.context.people, person_id: ada.id)
  let hello = mattermost_support.post(ada, "hello")
  assert pass(hub, ada, [hello], at)
    == ["Your access to Kumoren was closed by an administrator."]
  assert questions(company) == 0
  assert mattermost.is_handled(hub.store, hello.id) == Ok(True)
  assert texts(hub, ada) == []
}

/// Otherwise the bot would read a channel every two seconds for days.
pub fn a_channel_that_waits_for_a_sign_in_is_not_read_again_test() -> Nil {
  use company <- company
  let ada = away(company)
  let hub = while(company, No)
  let hello = mattermost_support.post(ada, "hello")
  let read = fn() { list.length(mattermost_support.drain(hub.reads)) }
  let assert [_] = pass(hub, ada, [hello], at)
  assert read() == 1
  assert pass(hub, ada, [hello], at) == []
  assert read() == 0
  // The answer of the bot is a post too.
  assert pass(hub, ada, [hello], at + 1) == []
  assert read() == 1
  assert pass(hub, ada, [hello], at + 1) == []
  assert read() == 0
  let _ = sign_in(company)
  assert pass(hub, ada, [hello], at + 1) == []
  assert read() == 1
  assert texts(hub, ada) == ["hello"]
}

/// The account may be linked to a person who can never sign in again.
pub fn a_link_code_gets_through_a_channel_that_waits_test() -> Nil {
  use company <- company
  let gone = away(company)
  let hub = while(company, No)
  let hello = mattermost_support.post(gone, "hello")
  let assert [_] = pass(hub, gone, [hello], at)
  let new = company_people.someone(hub.db, "Ada").id
  let assert Ok(code) = mattermost.issue_code(hub.store, new)
  let link =
    mattermost.Post(
      ..mattermost_support.post(gone, "link " <> code),
      create_at: at + 1,
    )
  let assert [linked] = pass(hub, gone, [hello, link], at + 1)
  assert string.contains(linked, "is linked")
  assert mattermost.person_of(hub.store, gone.account) == Ok(Some(new))
  // The message goes on for the person of the new link.
  assert texts(hub, mattermost_support.Person(..gone, id: new)) == ["hello"]
  assert texts(hub, gone) == []
}

pub fn a_reason_that_was_not_delivered_is_said_later_test() -> Nil {
  use company <- company
  let ada = away(company)
  let hub = while(company, No)
  let hello = mattermost_support.post(ada, "hello")
  let channel = mattermost.Channel(..ada.channel, last_post_at: at)
  poller.pass(
    mattermost_support.with_mattermost(
      hub,
      [channel],
      [#(channel.id, hello)],
      fn(_, _) { Error("status 500") },
    ),
  )
  let assert [said] = pass(hub, ada, [hello], at)
  assert string.contains(said, "sign in once")
}
