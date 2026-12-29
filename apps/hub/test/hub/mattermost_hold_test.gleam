//// Posts of people whose browser is away: the provider decides whether they
//// start, wait or are turned away.

import audit
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/away_support
import hub/company_people
import hub/mattermost/poller
import hub/mattermost_support.{type Hub}
import hub/support
import mattermost
import people

pub fn a_message_starts_after_the_provider_confirms_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub = away_support.while(company, away_support.Yes)
  let hello = mattermost_support.post(ada, "hello")
  assert away_support.pass(hub, ada, [hello], away_support.at) == []
  assert away_support.questions(company) == 1
  assert away_support.texts(hub, ada) == ["hello"]
}

pub fn a_refusal_holds_the_message_and_stops_open_work_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub = away_support.while(company, away_support.Yes)
  support.drain(hub.context)
  let text = support.fresh("question")
  let first = mattermost_support.post(ada, text)
  assert away_support.pass(hub, ada, [first], away_support.at) == []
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

  away_support.time_passes()
  let hub = away_support.while(company, away_support.No)
  let next = mattermost_support.post(ada, "next")
  let assert [said] =
    away_support.pass(hub, ada, [first, next], away_support.at + 1)
  assert string.contains(said, "sign in once")
  assert step(hub) == #(409, "{\"error\":\"turn_stopped\"}")
  // The bot wrote, and later the person did too: it says nothing more.
  assert away_support.pass(hub, ada, [first, next], away_support.at + 2) == []
  let more = mattermost_support.post(ada, "more")
  assert away_support.pass(hub, ada, [first, next, more], away_support.at + 3)
    == []
  assert away_support.texts(hub, ada) == [text]
}

pub fn a_person_who_never_signed_in_gets_the_same_message_started_test() -> Nil {
  use company <- away_support.company
  // Signed in under the hub of before a restore: for this one nobody has ever
  // vouched for them, and only the row and the link are there.
  let id = away_support.sign_in(company)
  let assert Ok(_) = people.sign_everyone_out(company.hub.database)
  let ada = mattermost_support.linked_to(company.hub, id)
  let hub = away_support.while(company, away_support.Yes)
  let hello = mattermost_support.post(ada, "hello")
  let assert [said] = away_support.pass(hub, ada, [hello], away_support.at)
  assert string.contains(said, "sign in once")
  assert string.contains(said, "need not send it again")
  assert away_support.pass(hub, ada, [hello], away_support.at + 1) == []
  assert away_support.texts(hub, ada) == []
  assert away_support.sign_in(company) == id
  assert away_support.pass(hub, ada, [hello], away_support.at + 1) == []
  assert away_support.pass(hub, ada, [hello], away_support.at + 1) == []
  assert away_support.texts(hub, ada) == ["hello"]
}

pub fn a_person_whom_an_administrator_closed_is_turned_away_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub = away_support.while(company, away_support.Yes)
  let assert Ok(Nil) =
    people.disable(
      hub.context.people,
      person_id: ada.id,
      by: audit.Installation,
    )
  let hello = mattermost_support.post(ada, "hello")
  assert away_support.pass(hub, ada, [hello], away_support.at)
    == ["Your access to Kumonren was closed by an administrator."]
  assert away_support.questions(company) == 0
  assert mattermost.is_handled(hub.store, hello.id) == Ok(True)
  assert away_support.texts(hub, ada) == []
}

/// Otherwise the bot would read a channel every two seconds for days.
pub fn a_channel_that_waits_for_a_sign_in_is_not_read_again_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub = away_support.while(company, away_support.No)
  let hello = mattermost_support.post(ada, "hello")
  let read = fn() { list.length(mattermost_support.drain(hub.reads)) }
  let assert [_] = away_support.pass(hub, ada, [hello], away_support.at)
  assert read() == 1
  assert away_support.pass(hub, ada, [hello], away_support.at) == []
  assert read() == 0
  // The answer of the bot is a post too.
  assert away_support.pass(hub, ada, [hello], away_support.at + 1) == []
  assert read() == 1
  assert away_support.pass(hub, ada, [hello], away_support.at + 1) == []
  assert read() == 0
  let _ = away_support.sign_in(company)
  assert away_support.pass(hub, ada, [hello], away_support.at + 1) == []
  assert read() == 1
  assert away_support.texts(hub, ada) == ["hello"]
}

/// The account may be linked to a person who can never sign in again.
pub fn a_link_code_gets_through_a_channel_that_waits_test() -> Nil {
  use company <- away_support.company
  let gone = away_support.away(company)
  let hub = away_support.while(company, away_support.No)
  let hello = mattermost_support.post(gone, "hello")
  let assert [_] = away_support.pass(hub, gone, [hello], away_support.at)
  let new = company_people.someone(hub.database, "Ada").id
  let assert Ok(code) = mattermost.issue_code(hub.store, new)
  let link =
    mattermost.Post(
      ..mattermost_support.post(gone, "link " <> code),
      create_at: away_support.at + 1,
    )
  let assert [linked] =
    away_support.pass(hub, gone, [hello, link], away_support.at + 1)
  assert string.contains(linked, "is linked")
  assert mattermost.person_of(hub.store, gone.account) == Ok(Some(new))
  // The message goes on for the person of the new link.
  assert away_support.texts(hub, mattermost_support.Person(..gone, id: new))
    == ["hello"]
  assert away_support.texts(hub, gone) == []
}

pub fn a_reason_that_was_not_delivered_is_said_later_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub = away_support.while(company, away_support.No)
  let hello = mattermost_support.post(ada, "hello")
  let channel = mattermost.Channel(..ada.channel, last_post_at: away_support.at)
  poller.pass(
    mattermost_support.with_mattermost(
      hub,
      [channel],
      [#(channel.id, hello)],
      fn(_, _) { Error(mattermost.refused(500)) },
    ),
  )
  let assert [said] = away_support.pass(hub, ada, [hello], away_support.at)
  assert string.contains(said, "sign in once")
}
