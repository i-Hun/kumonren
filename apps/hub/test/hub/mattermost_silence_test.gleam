//// Posts of people whose browser is away while the provider gives no answer: how
//// long they wait, and what is no silence.

import gleam/erlang/process
import gleam/option.{None, Some}
import gleam/string
import hub/away_support
import hub/company_people
import hub/context.{Context}
import hub/mattermost/hold
import hub/mattermost/log
import hub/mattermost/recipient
import hub/mattermost_support.{type Hub, Hub, Sent}
import mattermost
import people

pub fn a_silent_provider_holds_the_message_until_it_answers_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub = away_support.while(company, away_support.Silence)
  let hello = mattermost_support.post(ada, "hello")
  let assert [said] = away_support.pass(hub, ada, [hello], away_support.at)
  assert string.contains(said, "does not answer")
  assert away_support.pass(hub, ada, [hello], away_support.at + 1) == []
  let more =
    mattermost.Post(
      ..mattermost_support.post(ada, "more"),
      create_at: away_support.at + 1,
    )
  assert away_support.pass(hub, ada, [more, hello], away_support.at + 2) == []
  assert away_support.texts(hub, ada) == []
  assert mattermost.is_handled(hub.store, hello.id) == Ok(False)
  let assert Ok(cursor) = mattermost.cursor(hub.store, ada.channel.id)
  assert cursor < away_support.at
  away_support.give_grant(company, ada.id)
  let hub = away_support.while(company, away_support.Yes)
  assert away_support.pass(hub, ada, [more, hello], away_support.at + 2) == []
  assert away_support.texts(hub, ada) == ["hello", "more"]
  assert mattermost.held(hub.store, ada.channel.id) == Ok(None)
}

/// An engine asks the provider about the same person: that is no silence.
pub fn while_somebody_else_asks_the_bot_says_nothing_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub = away_support.while(company, away_support.Yes)
  let begun = process.new_subject()
  let done = process.new_subject()
  let word =
    people.Confirmed(
      subject: company.subject,
      name: "Ada",
      refresh_token: Some("r2"),
    )
  let slow =
    company_people.provider(
      away_support.fresh_seconds,
      fn(_) { Ok(word) },
      fn(_) {
        let go = process.new_subject()
        process.send(begun, go)
        let assert Ok(Nil) = process.receive(go, 5000)
        Ok(word)
      },
    )
  let engine = company_people.hub_of(hub.context, slow)
  process.spawn(fn() { process.send(done, engine.is_active(ada.id)) })
  let assert Ok(go) = process.receive(begun, 5000)
  let hello = mattermost_support.post(ada, "hello")
  assert away_support.pass(hub, ada, [hello], away_support.at) == []
  assert mattermost.held(hub.store, ada.channel.id) == Ok(None)
  assert mattermost.is_handled(hub.store, hello.id) == Ok(False)
  assert away_support.texts(hub, ada) == []
  process.send(go, Nil)
  assert process.receive(done, 5000) == Ok(Ok(True))
  assert away_support.pass(hub, ada, [hello], away_support.at) == []
  assert away_support.pass(hub, ada, [hello], away_support.at) == []
  assert away_support.texts(hub, ada) == ["hello"]
  assert away_support.questions(company) == 0
}

const day = 86_400

/// The days before the sign-in were no silence of the provider.
pub fn a_silence_after_days_of_waiting_for_the_sign_in_begins_anew_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub = away_support.while(company, away_support.No)
  let hello = mattermost_support.post(ada, "hello")
  let assert [said] = away_support.pass(hub, ada, [hello], away_support.at)
  assert string.contains(said, "sign in once")
  assert away_support.sign_in(company) == ada.id
  away_support.give_grant(company, ada.id)
  away_support.time_passes()
  let hub =
    away_support.later(
      away_support.while(company, away_support.Silence),
      3 * day,
    )
  let assert [said] = away_support.pass(hub, ada, [hello], away_support.at + 1)
  assert string.contains(said, "does not answer")
  assert mattermost.is_handled(hub.store, hello.id) == Ok(False)
  away_support.give_grant(company, ada.id)
  let hub =
    away_support.later(away_support.while(company, away_support.Yes), 3 * day)
  assert away_support.pass(hub, ada, [hello], away_support.at + 2) == []
  assert away_support.texts(hub, ada) == ["hello"]
}

pub fn a_hub_that_was_down_for_a_day_lets_the_message_wait_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub =
    away_support.later(away_support.while(company, away_support.Silence), day)
  let hello = mattermost_support.post(ada, "hello")
  let assert [said] = away_support.pass(hub, ada, [hello], away_support.at)
  assert string.contains(said, "does not answer")
  assert away_support.pass(hub, ada, [hello], away_support.at + 1) == []
  assert mattermost.is_handled(hub.store, hello.id) == Ok(False)
  away_support.give_grant(company, ada.id)
}

/// With a limit of one second instead of six hours.
pub fn a_message_that_waited_too_long_is_turned_away_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub = away_support.while(company, away_support.Silence)
  let hello = mattermost_support.post(ada, "hello")
  let decide = fn(hub: Hub) {
    let hub =
      mattermost_support.with_mattermost(hub, [], [], fn(to, text) {
        process.send(hub.sent, Sent(to, text))
        Ok(Nil)
      })
    let assert Some(bot) = hub.mattermost
    hold.decide(
      hub,
      bot,
      ada.channel,
      hello,
      recipient.of(hub.database, ada.id),
      limit: 1,
    )
  }
  assert decide(away_support.later(hub, day)) == Error(log.Waiting)
  let assert [_] = mattermost_support.said(hub, ada)
  process.sleep(2100)
  // The silence is long, and this message is new.
  assert decide(away_support.later(hub, 1)) == Error(log.Waiting)
  let assert Ok(hold.TurnAway(reply:)) = decide(away_support.later(hub, day))
  assert string.contains(reply, "was not started")
  assert mattermost_support.said(hub, ada) == []
  // Once the provider has answered, the next silence begins its own time.
  away_support.give_grant(company, ada.id)
  assert decide(away_support.later(
      away_support.while(company, away_support.Yes),
      day,
    ))
    == Ok(hold.Start)
  away_support.time_passes()
  assert decide(away_support.later(hub, day)) == Error(log.Waiting)
  away_support.give_grant(company, ada.id)
}

pub fn the_wait_counts_from_the_silence_or_the_later_post_test() -> Nil {
  assert hold.silence_seconds(21_601, 1000, 90_000) == 21_601
  assert hold.silence_seconds(90_000, 1000, 21_602) == 21_601
  assert hold.limit_seconds == 21_600
}

/// Nobody knows then what the provider would say.
pub fn a_failure_of_the_database_is_no_silence_of_the_provider_test() -> Nil {
  use company <- away_support.company
  let ada = away_support.away(company)
  let hub =
    away_support.later(away_support.while(company, away_support.Yes), day)
  let broken =
    Hub(
      ..hub,
      context: Context(..hub.context, may_start: fn(_) {
        Error(people.TryAgain("database"))
      }),
    )
  let hello = mattermost_support.post(ada, "hello")
  assert away_support.pass(broken, ada, [hello], away_support.at) == []
  assert mattermost.held(hub.store, ada.channel.id) == Ok(None)
  assert mattermost.is_handled(hub.store, hello.id) == Ok(False)
  assert away_support.pass(hub, ada, [hello], away_support.at) == []
  assert away_support.texts(hub, ada) == ["hello"]
}
