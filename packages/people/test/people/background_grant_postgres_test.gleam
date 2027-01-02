//// The background grant on a real PostgreSQL: who asks the provider, with which
//// token, and what ends it.

import audit
import gleam/bit_array
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import people
import people/action_log
import people/ports
import people/secret
import people/test_database
import people/test_database/sql
import people/vault
import people_background as away
import pog

/// Someone who signed in and gave a grant with the token `refresh-token`. The
/// provider answers every question with `answer` and writes the token down.
fn granted(
  database: pog.Connection,
  answer: fn() -> Result(ports.Confirmed, ports.ProviderError),
) -> Granted {
  granted_at(database, test_database.issuer, answer)
}

fn granted_at(
  database: pog.Connection,
  issuer: String,
  answer: fn() -> Result(ports.Confirmed, ports.ProviderError),
) -> Granted {
  // What another test left would keep every question back.
  let assert Ok(_) = sql.forget_silence(database)
  let store = people.postgres(database)
  let asked = process.new_subject()
  let provider =
    ports.Provider(
      ..test_database.provider(asked, test_database.fresh(), answer),
      issuer:,
    )
  let assert Ok(people.SignedIn(person:, cookie:)) =
    test_database.sign_in(store, provider)
  let assert Ok(Nil) = test_database.give(store, provider, person.id)
  Granted(id: person.id, cookie:, store:, provider:, asked:)
}

type Granted {
  Granted(
    id: String,
    cookie: String,
    store: people.Store,
    provider: people.Provider,
    asked: process.Subject(String),
  )
}

/// The person sends a request from the browser with this cookie.
fn visit(ada: Granted, cookie: String) -> Result(people.Visit, people.Refusal) {
  people.resume_session(
    ada.store,
    Some(ada.provider),
    cookie:,
    unattended: False,
  )
}

fn yes(token: String) -> Result(ports.Confirmed, ports.ProviderError) {
  Ok(ports.Confirmed("subject", "Ada", None, Some(token)))
}

fn silence() -> Result(ports.Confirmed, ports.ProviderError) {
  Error(ports.Unanswered("timeout"))
}

fn refusal() -> Result(ports.Confirmed, ports.ProviderError) {
  Error(ports.Denied("invalid_grant"))
}

pub fn many_callers_ask_once_and_with_the_last_token_test() -> Nil {
  use database <- test_database.with_db
  let ada =
    granted(database, fn() {
      process.sleep(200)
      yes("refresh-2")
    })
  test_database.age_word(database, ada.id, 5000.0)
  let go_on = fn() { away.may_go_on(ada.store, Some(ada.provider), ada.id) }
  let answers = list.repeat(go_on, 6) |> test_database.at_once
  assert answers == list.repeat(Ok(True), 6)
  assert process.receive(ada.asked, 0) == Ok("refresh-token")
  assert process.receive(ada.asked, 0) == Error(Nil)
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Ok(people.MayStart)
  assert process.receive(ada.asked, 0) == Error(Nil)
  test_database.age_word(database, ada.id, 300.0)
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Ok(people.MayStart)
  assert process.receive(ada.asked, 0) == Ok("refresh-2")
}

pub fn after_silence_nobody_asks_again_at_once_test() -> Nil {
  use database <- test_database.with_db
  let ada = granted(database, silence)
  let bob = granted(database, fn() { yes("refresh-2") })
  test_database.age_word(database, ada.id, 5000.0)
  test_database.age_word(database, bob.id, 5000.0)
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Ok(people.NoAnswer("timeout"))
  assert process.receive(ada.asked, 0) == Ok("refresh-token")
  // Neither about her nor about anybody else.
  let assert Ok(people.NoAnswer(_)) =
    away.may_start(ada.store, Some(ada.provider), ada.id)
  let assert Ok(people.NoAnswer(_)) =
    away.may_start(bob.store, Some(bob.provider), bob.id)
  assert away.may_go_on(ada.store, Some(ada.provider), ada.id) == Ok(True)
  assert process.receive(ada.asked, 0) == Error(Nil)
  assert process.receive(bob.asked, 0) == Error(Nil)
  // Others are asked about after ten seconds, she herself after a minute.
  test_database.age_question(database, ada.id, 11.0, 11.0)
  assert away.may_start(bob.store, Some(bob.provider), bob.id)
    == Ok(people.MayStart)
  assert process.receive(bob.asked, 0) == Ok("refresh-token")
  let assert Ok(people.NoAnswer(_)) =
    away.may_start(ada.store, Some(ada.provider), ada.id)
  assert process.receive(ada.asked, 0) == Error(Nil)
  test_database.age_question(database, ada.id, 50.0, 50.0)
  let assert Ok(people.NoAnswer(_)) =
    away.may_start(ada.store, Some(ada.provider), ada.id)
  assert process.receive(ada.asked, 0) == Ok("refresh-token")
  let assert Ok(_) = sql.forget_silence(database)
  Nil
}

/// New work waits for a word that is written down, and nobody else has to wait.
pub fn a_word_that_is_not_recorded_keeps_the_new_grant_test() -> Nil {
  use database <- test_database.with_db
  let answers = process.new_subject()
  process.send(answers, Error(ports.Unrecorded(Some("refresh-2"))))
  process.send(answers, yes("refresh-3"))
  let ada =
    granted(database, fn() {
      let assert Ok(answer) = process.receive(answers, 0)
      answer
    })
  let bob = granted(database, fn() { yes("refresh-2") })
  test_database.age_word(database, ada.id, 5000.0)
  test_database.age_word(database, bob.id, 5000.0)
  let start = fn(person: Granted) {
    away.may_start(person.store, Some(person.provider), person.id)
  }
  assert start(ada) == Ok(people.NoAnswer("sign-in not recorded"))
  assert start(bob) == Ok(people.MayStart)
  assert start(ada) == Ok(people.MayStart)
  assert process.receive(ada.asked, 0) == Ok("refresh-token")
  assert process.receive(ada.asked, 0) == Ok("refresh-2")
}

/// The answer comes so late that others asked meanwhile. One of them got a new
/// token, and the next one still waits for an answer to it.
pub fn a_late_answer_does_not_replace_a_newer_grant_test() -> Nil {
  use database <- test_database.with_db
  let answers = process.new_subject()
  let ada =
    granted(database, fn() {
      let assert Ok(answer) = process.receive(answers, 0)
      answer
    })
  let start = fn(provider) { away.may_start(ada.store, Some(provider), ada.id) }
  let late =
    test_database.provider(process.new_subject(), "subject", fn() {
      test_database.age_question(database, ada.id, 61.0, 61.0)
      process.send(answers, yes("newer"))
      assert start(ada.provider) == Ok(people.MayStart)
      test_database.age_word(database, ada.id, 5000.0)
      process.send(answers, silence())
      assert start(ada.provider) == Ok(people.NoAnswer("timeout"))
      Error(ports.Unrecorded(Some("late")))
    })
  test_database.age_word(database, ada.id, 5000.0)
  assert start(late) == Ok(people.NoAnswer("sign-in not recorded"))
  test_database.age_question(database, ada.id, 61.0, 61.0)
  process.send(answers, yes("last"))
  assert start(ada.provider) == Ok(people.MayStart)
  assert list.map([1, 2, 3], fn(_) { process.receive(ada.asked, 0) })
    == [Ok("refresh-token"), Ok("newer"), Ok("newer")]
  let assert Ok(_) = sql.forget_silence(database)
  Nil
}

pub fn a_silent_provider_stops_no_question_to_another_one_test() -> Nil {
  use database <- test_database.with_db
  let pat = granted_at(database, "https://partner.example", silence)
  let pia =
    granted_at(database, "https://partner.example", fn() { yes("refresh-2") })
  let ann = granted(database, fn() { yes("refresh-2") })
  list.each([pat, pia, ann], fn(person) {
    test_database.age_word(database, person.id, 5000.0)
  })
  let start = fn(person: Granted) {
    away.may_start(person.store, Some(person.provider), person.id)
  }
  assert start(pat) == Ok(people.NoAnswer("timeout"))
  let assert Ok(people.NoAnswer(_)) = start(pia)
  assert process.receive(pia.asked, 0) == Error(Nil)
  assert start(ann) == Ok(people.MayStart)
  assert process.receive(ann.asked, 0) == Ok("refresh-token")
  let assert Ok(_) = sql.forget_silence(database)
  Nil
}

pub fn a_refusal_ends_the_grant_the_word_and_old_sessions_test() -> Nil {
  use database <- test_database.with_db
  let ada = granted(database, refusal)
  test_database.age_word(database, ada.id, 5000.0)
  assert away.may_go_on(ada.store, Some(ada.provider), ada.id) == Ok(False)
  assert process.receive(ada.asked, 0) == Ok("refresh-token")
  assert away.grant(ada.store, ada.id) == Ok(people.Absent)
  assert people.is_active(ada.store, person_id: ada.id) == Ok(False)
  // The session was confirmed at the sign-in a moment ago and still has to ask.
  assert visit(ada, ada.cookie) == Error(people.NotSignedIn)
  assert process.receive(ada.asked, 0) == Ok("refresh-token")
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Error(people.NotSignedIn)
  let who = audit.Person(ada.id)
  assert action_log.who(database, "person/" <> ada.id)
    == [
      #("sign_in", who, None, audit.Allowed),
      #("background.granted", who, None, audit.Done),
      #("background.refused", who, None, audit.Denied),
      #("session.refused", who, None, audit.Denied),
    ]
}

/// The person changes their mind while the provider is asked.
fn meanwhile(
  database: pog.Connection,
  answer: Result(ports.Confirmed, ports.ProviderError),
  change: fn(Granted) -> Nil,
) -> #(Granted, Result(Bool, people.Refusal)) {
  let begun = process.new_subject()
  let ada =
    granted(database, fn() {
      let go = process.new_subject()
      process.send(begun, go)
      let assert Ok(Nil) = process.receive(go, 5000)
      answer
    })
  test_database.age_word(database, ada.id, 5000.0)
  let done = process.new_subject()
  process.spawn(fn() {
    process.send(done, away.may_go_on(ada.store, Some(ada.provider), ada.id))
  })
  let assert Ok(go) = process.receive(begun, 5000)
  change(ada)
  process.send(go, Nil)
  let assert Ok(outcome) = process.receive(done, 5000)
  #(ada, outcome)
}

/// The provider is not silent, it has not answered yet.
pub fn while_one_asks_another_caller_hears_neither_yes_nor_silence_test() -> Nil {
  use database <- test_database.with_db
  let #(ada, outcome) =
    meanwhile(database, yes("refresh-2"), fn(ada) {
      assert away.may_start(ada.store, Some(ada.provider), ada.id)
        == Ok(people.AskAgain)
      assert away.may_go_on(ada.store, Some(ada.provider), ada.id) == Ok(True)
    })
  assert outcome == Ok(True)
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Ok(people.MayStart)
  assert process.receive(ada.asked, 0) == Ok("refresh-token")
  assert process.receive(ada.asked, 0) == Error(Nil)
}

/// A silence ends with the next question: from then on somebody asks.
pub fn a_new_question_after_silence_is_no_silence_test() -> Nil {
  use database <- test_database.with_db
  let ada = granted(database, silence)
  test_database.age_word(database, ada.id, 5000.0)
  let assert Ok(people.NoAnswer(_)) =
    away.may_start(ada.store, Some(ada.provider), ada.id)
  test_database.age_question(database, ada.id, 61.0, 61.0)
  let begun = process.new_subject()
  let done = process.new_subject()
  let slow =
    ports.Provider(..ada.provider, refresh: fn(_, _) {
      let go = process.new_subject()
      process.send(begun, go)
      let assert Ok(Nil) = process.receive(go, 5000)
      yes("refresh-2")
    })
  process.spawn(fn() {
    process.send(done, away.may_start(ada.store, Some(slow), ada.id))
  })
  let assert Ok(go) = process.receive(begun, 5000)
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Ok(people.AskAgain)
  process.send(go, Nil)
  assert process.receive(done, 5000) == Ok(Ok(people.MayStart))
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Ok(people.MayStart)
}

/// The refusal is about the token that was replaced meanwhile.
pub fn a_late_refusal_does_not_touch_a_newer_grant_test() -> Nil {
  use database <- test_database.with_db
  let #(ada, outcome) =
    meanwhile(database, refusal(), fn(ada) {
      assert test_database.give(ada.store, ada.provider, ada.id) == Ok(Nil)
    })
  assert outcome == Ok(True)
  assert people.is_active(ada.store, person_id: ada.id) == Ok(True)
  assert away.grant(ada.store, ada.id) == Ok(people.Given)
  // Her open browser is not asked about either.
  let assert Ok(_) = visit(ada, ada.cookie)
  assert process.receive(ada.asked, 0) == Ok("refresh-token")
  assert process.receive(ada.asked, 0) == Error(Nil)
  let names =
    action_log.about(database, "person/" <> ada.id)
    |> list.map(fn(action) { action.name })
  assert names == ["sign_in", "background.granted", "background.granted"]
}

/// The grant is lost, and what the provider said about the person since then
/// counts.
pub fn a_late_refusal_does_not_take_the_word_of_a_newer_sign_in_test() -> Nil {
  use database <- test_database.with_db
  let signed_in = process.new_subject()
  let #(ada, outcome) =
    meanwhile(database, refusal(), fn(ada) {
      let assert Ok(people.SignedIn(cookie:, ..)) =
        test_database.sign_in(ada.store, ada.provider)
      process.send(signed_in, cookie)
    })
  assert outcome == Ok(True)
  assert people.is_active(ada.store, person_id: ada.id) == Ok(True)
  assert away.grant(ada.store, ada.id) == Ok(people.Absent)
  let resume = fn(cookie) { visit(ada, cookie) }
  let assert Ok(new) = process.receive(signed_in, 0)
  let assert Ok(_) = resume(new)
  assert process.receive(ada.asked, 0) == Ok("refresh-token")
  assert process.receive(ada.asked, 0) == Error(Nil)
}

pub fn withdrawn_while_the_provider_is_asked_stays_withdrawn_test() -> Nil {
  use database <- test_database.with_db
  use answer <- list.each([yes("refresh-2"), refusal(), silence()])
  let #(ada, _) =
    meanwhile(database, answer, fn(ada) {
      assert away.withdraw_grant(ada.store, ada.id) == Ok(Nil)
    })
  assert away.grant(ada.store, ada.id) == Ok(people.Withdrawn)
  let assert Ok(returned) = sql.read_grant_row(database, ada.id)
  let assert [row] = returned.rows
  assert row.sealed == None
  // And the answer did not count as a word.
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Error(people.NotSignedIn)
  let assert Ok(_) = sql.forget_silence(database)
  Nil
}

pub fn disabled_while_the_provider_is_asked_stays_disabled_test() -> Nil {
  use database <- test_database.with_db
  let #(ada, outcome) =
    meanwhile(database, yes("refresh-2"), fn(ada) {
      assert people.disable(
          ada.store,
          person_id: ada.id,
          by: audit.Installation,
        )
        == Ok(Nil)
    })
  assert outcome == Ok(False)
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Error(people.PersonDisabled)
  assert away.grant(ada.store, ada.id) == Ok(people.Absent)
  assert people.enable(ada.store, person_id: ada.id, by: audit.Installation)
    == Ok(Nil)
  // Neither the word nor the grant came back with the answer.
  assert people.is_active(ada.store, person_id: ada.id) == Ok(False)
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Error(people.NotSignedIn)
}

pub fn a_copy_of_the_grants_opens_nothing_test() -> Nil {
  use database <- test_database.with_db
  let ada = granted(database, fn() { yes("refresh-2") })
  let assert Ok(returned) = sql.read_grant_row(database, ada.id)
  let assert [row] = returned.rows
  assert !string.contains(row.content, "refresh-token")
  let written = bit_array.base16_encode(<<"refresh-token":utf8>>)
  assert !string.contains(string.uppercase(row.content), written)
  let assert Some(sealed) = row.sealed
  let mine = vault.vault(test_database.grant_secret)
  assert vault.open(mine, ada.id, sealed) == Ok("refresh-token")
  assert vault.open(vault.vault("another secret"), ada.id, sealed)
    == Error(secret.NotOpened)
  assert vault.open(mine, "somebody else", sealed) == Error(secret.NotOpened)
  assert !string.contains(
    string.inspect(ada.provider),
    test_database.grant_secret,
  )
}

/// Whoever can write into the table still cannot use the grant of another person.
pub fn a_moved_grant_is_never_sent_test() -> Nil {
  use database <- test_database.with_db
  let ada = granted(database, fn() { yes("refresh-2") })
  let eve = granted(database, fn() { yes("refresh-2") })
  let assert Ok(_) = sql.move_grant(database, ada.id, eve.id)
  test_database.age_word(database, eve.id, 5000.0)
  assert away.may_start(eve.store, Some(eve.provider), eve.id)
    == Error(people.NotSignedIn)
  assert process.receive(eve.asked, 0) == Error(Nil)
  assert away.grant(eve.store, eve.id) == Ok(people.Given)
}

pub fn a_withdrawal_holds_until_the_person_allows_it_again_test() -> Nil {
  use database <- test_database.with_db
  let ada = granted(database, fn() { yes("refresh-2") })
  assert away.grant(ada.store, ada.id) == Ok(people.Given)
  assert away.wants_grant(ada.store, Some(ada.provider), ada.id) == Ok(False)
  assert away.allow_grant(ada.store, ada.id) == Ok(Nil)
  assert away.grant(ada.store, ada.id) == Ok(people.Given)
  assert away.withdraw_grant(ada.store, ada.id) == Ok(Nil)
  assert away.wants_grant(ada.store, Some(ada.provider), ada.id) == Ok(False)
  assert test_database.give(ada.store, ada.provider, ada.id)
    == Error(people.AttemptRefused)
  assert away.grant(ada.store, ada.id) == Ok(people.Withdrawn)
  // Another sign-in changes nothing about it.
  let assert Ok(_) = test_database.sign_in(ada.store, ada.provider)
  assert away.wants_grant(ada.store, Some(ada.provider), ada.id) == Ok(False)
  assert away.allow_grant(ada.store, ada.id) == Ok(Nil)
  assert away.wants_grant(ada.store, Some(ada.provider), ada.id) == Ok(True)
  assert test_database.give(ada.store, ada.provider, ada.id) == Ok(Nil)
  assert away.grant(ada.store, ada.id) == Ok(people.Given)
  let names =
    action_log.about(database, "person/" <> ada.id)
    |> list.map(fn(action) { action.name })
  assert names
    == [
      "sign_in", "background.granted", "background.withdrawn", "sign_in",
      "background.granted",
    ]
}

/// Before the first grant too: then a sign-in never asks for one.
pub fn a_withdrawal_needs_no_grant_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let provider =
    test_database.provider(process.new_subject(), test_database.fresh(), fn() {
      yes("refresh-2")
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, provider)
  assert away.wants_grant(store, Some(provider), person.id) == Ok(True)
  assert away.withdraw_grant(store, person.id) == Ok(Nil)
  assert away.wants_grant(store, Some(provider), person.id) == Ok(False)
  assert away.withdraw_grant(store, "nobody") == Error(people.UnknownPerson)
}

/// A grant says also that the provider knows the person now.
pub fn a_new_grant_is_a_fresh_word_test() -> Nil {
  use database <- test_database.with_db
  let ada = granted(database, fn() { yes("refresh-2") })
  test_database.age_word(database, ada.id, 5000.0)
  assert test_database.give(ada.store, ada.provider, ada.id) == Ok(Nil)
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Ok(people.MayStart)
  assert process.receive(ada.asked, 0) == Error(Nil)
}

pub fn what_ends_a_grant_and_what_does_not_test() -> Nil {
  use database <- test_database.with_db
  let ada = granted(database, refusal)
  let bob = granted(database, fn() { yes("refresh-2") })
  assert away.withdraw_grant(bob.store, bob.id) == Ok(Nil)
  // Neither a sign-out nor a refused browser: the hub asks for itself.
  assert people.sign_out(ada.store, cookie: ada.cookie) == Ok(Nil)
  let assert Ok(other) = test_database.sign_in(ada.store, ada.provider)
  test_database.age(database, other.cookie, 1000.0, 0.0, 901.0)
  assert visit(ada, other.cookie) == Error(people.NotSignedIn)
  assert away.grant(ada.store, ada.id) == Ok(people.Given)
  // Disabling deletes it, and a withdrawal stays known.
  assert people.disable(ada.store, person_id: ada.id, by: audit.Installation)
    == Ok(Nil)
  assert people.disable(bob.store, person_id: bob.id, by: audit.Installation)
    == Ok(Nil)
  assert away.grant(ada.store, ada.id) == Ok(people.Absent)
  assert away.grant(bob.store, bob.id) == Ok(people.Withdrawn)
  assert test_database.give(ada.store, ada.provider, ada.id)
    == Error(people.PersonDisabled)
}

pub fn a_restore_deletes_grants_and_keeps_withdrawals_test() -> Nil {
  use database <- test_database.with_db
  let ada = granted(database, fn() { yes("refresh-2") })
  let bob = granted(database, fn() { yes("refresh-2") })
  assert away.withdraw_grant(bob.store, bob.id) == Ok(Nil)
  let assert Ok(_) = people.sign_everyone_out(database)
  assert away.grant(ada.store, ada.id) == Ok(people.Absent)
  assert away.may_start(ada.store, Some(ada.provider), ada.id)
    == Error(people.NotSignedIn)
  assert away.grant(bob.store, bob.id) == Ok(people.Withdrawn)
}
