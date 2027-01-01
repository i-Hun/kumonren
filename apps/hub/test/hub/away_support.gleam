//// Somebody of a company whose browser is away, and what the bot tells them. The
//// people are real, only the provider is a stand-in.

import gleam/bit_array
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import hub/company_people
import hub/context.{Context}
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person, Hub, Sent}
import hub/support
import identity
import mattermost
import people
import people_background as away
import sessions

/// How long the hub takes a word of this provider. Then a person counts as away
/// as they do after five minutes.
pub const fresh_seconds = 2

pub type Company {
  Company(hub: Hub, subject: String, asked: Subject(String))
}

pub fn company(run: fn(Company) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  let subject = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  run(Company(hub:, subject:, asked: process.new_subject()))
}

pub type Answer {
  Yes
  No
  Silence
}

pub fn provider(company: Company, answer: Answer) -> people.Provider {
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
pub fn questions(company: Company) -> Int {
  mattermost_support.drain(company.asked)
  |> list.count(fn(subject) { subject == company.subject })
}

/// The hub while the provider answers like this.
pub fn while(company: Company, answer: Answer) -> Hub {
  let hub = company.hub
  let context = company_people.hub_of(hub.context, provider(company, answer))
  Hub(..hub, context:)
}

pub fn sign_in(company: Company) -> String {
  let attempt = people.new_attempt()
  let assert Ok(people.SignedIn(person:, ..)) =
    people.sign_in_company(
      company.hub.context.people,
      provider(company, Yes),
      door: people.Everybody(first_administrator: None),
      attempt:,
      state: people.attempt_state(attempt),
      code: "code",
      open: fn(_, start) { start(company.hub.context.people, False) },
    )
  person.id
}

/// Ada signed in and gave a grant, long ago, and linked her account.
pub fn away(company: Company) -> Person {
  let id = sign_in(company)
  give_grant(company, id)
  let person = mattermost_support.linked_to(company.hub, id)
  time_passes()
  person
}

/// It also ends the pause after a silent provider, which is a minute for this
/// person and ten seconds for everybody else, so also for the next test.
pub fn give_grant(company: Company, id: String) -> Nil {
  let attempt = people.new_attempt()
  let state = people.attempt_state(attempt)
  let store = company.hub.context.people
  let assert Ok(Nil) =
    away.keep_grant(
      store,
      Some(provider(company, Yes)),
      id,
      attempt,
      state,
      "code",
      keeping: fn(keep) { keep(store) },
    )
  Nil
}

pub fn time_passes() -> Nil {
  process.sleep(fresh_seconds * 1000 + 100)
}

/// A pass with these posts, the last of them at `last` as Mattermost lists it.
pub fn pass(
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

pub const at = 9_000_000_000_000

pub fn texts(hub: Hub, person: Person) -> List(String) {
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

/// The clock of the hub, so many seconds after the posts were written.
pub fn later(hub: Hub, seconds: Int) -> Hub {
  let clock = identity.clock(now: fn() { at / 1000 + seconds })
  Hub(..hub, context: Context(..hub.context, clock:))
}
