import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import people
import people/ask_provider/handler
import people/domain
import people/ports
import people/test_database
import people/test_database/sql
import people/vault
import people_background as away
import storage

const company = domain.Person("id", "https://login.example", "ada", "Ada")

pub fn a_fresh_answer_wins_over_a_busy_grant_test() -> Nil {
  let stale =
    ports.Known(company, domain.Admitted, Some(300), timestamp.system_time())
  assert handler.after_asking(Some(stale), domain.fresh_limit, handler.Busy)
    == Ok(handler.AskAgain)
  assert handler.after_asking(
      Some(ports.Known(..stale, vouched: None)),
      domain.fresh_limit,
      handler.Busy,
    )
    == Ok(handler.AskAgain)
  let fresh = ports.Known(..stale, vouched: Some(299))
  assert handler.after_asking(Some(fresh), domain.fresh_limit, handler.Busy)
    == Ok(handler.MayStart)
}

pub fn a_recent_browser_word_only_substitutes_for_a_missing_grant_test() -> Nil {
  let recent =
    ports.Known(
      company,
      domain.Admitted,
      Some(domain.confirm_limit - 1),
      timestamp.system_time(),
    )
  assert handler.after_asking(
      Some(recent),
      domain.fresh_limit,
      handler.WithoutGrant,
    )
    == Ok(handler.MayStart)
  assert handler.after_asking(
      Some(recent),
      domain.fresh_limit,
      handler.NothingToAsk,
    )
    == Error(handler.NotSignedIn)
  let old = ports.Known(..recent, vouched: Some(domain.confirm_limit))
  assert handler.after_asking(
      Some(old),
      domain.fresh_limit,
      handler.WithoutGrant,
    )
    == Error(handler.NotSignedIn)
  let none = ports.Known(..recent, vouched: None)
  assert handler.after_asking(
      Some(none),
      domain.fresh_limit,
      handler.WithoutGrant,
    )
    == Error(handler.NotSignedIn)
}

pub fn admission_takes_precedence_over_a_fresh_word_test() -> Nil {
  use standing <- list.each([domain.ShutOut, domain.Waiting])
  let fresh = ports.Known(company, standing, Some(0), timestamp.system_time())
  assert handler.after_asking(Some(fresh), domain.fresh_limit, handler.Answered)
    == Error(handler.Disabled)
}

pub fn without_a_grant_a_browser_can_still_vouch_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let asked = process.new_subject()
  let provider =
    test_database.provider(asked, test_database.fresh(), fn() {
      panic as "unexpected refresh"
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, provider)
  use withdraw <- list.each([False, True])
  let grant = case withdraw {
    False -> people.Absent
    True -> {
      assert away.withdraw_grant(store, person.id) == Ok(Nil)
      people.Withdrawn
    }
  }
  assert away.grant(store, person.id) == Ok(grant)
  test_database.age_word(database, person.id, 400.0)
  assert away.may_start(store, Some(provider), person.id) == Ok(people.MayStart)
  test_database.age_word(database, person.id, 900.0)
  assert away.may_start(store, Some(provider), person.id)
    == Error(people.NotSignedIn)
  assert away.may_go_on(store, Some(provider), person.id) == Ok(True)
  assert process.receive(asked, 0) == Error(Nil)
}

pub fn another_provider_is_not_asked_about_a_grant_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let asked = process.new_subject()
  let provider =
    test_database.provider(asked, test_database.fresh(), fn() {
      panic as "unexpected refresh"
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, provider)
  assert test_database.give(store, provider, person.id) == Ok(Nil)
  test_database.age_word(database, person.id, 400.0)
  let other = ports.Provider(..provider, issuer: "https://other.example")
  use provider <- list.each([None, Some(other)])
  assert away.may_start(store, provider, person.id) == Error(people.NotSignedIn)
  assert away.may_go_on(store, provider, person.id) == Ok(True)
  assert away.grant(store, person.id) == Ok(people.Given)
  assert process.receive(asked, 0) == Error(Nil)
}

pub fn a_changed_secret_keeps_the_grant_for_the_right_one_test() -> Nil {
  use database <- test_database.with_db
  let assert Ok(_) = sql.forget_silence(database)
  let store = people.postgres(database)
  let asked = process.new_subject()
  let subject = test_database.fresh()
  let provider =
    test_database.provider(asked, subject, fn() {
      Ok(ports.Confirmed(subject, "Ada", None, None))
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, provider)
  assert test_database.give(store, provider, person.id) == Ok(Nil)
  let changed = ports.Provider(..provider, vault: vault.vault("changed"))
  assert away.wants_grant(store, Some(provider), person.id) == Ok(False)
  assert away.wants_grant(store, Some(changed), person.id) == Ok(True)
  assert away.wants_grant(store, None, person.id) == Ok(False)
  test_database.age_word(database, person.id, 400.0)
  assert away.may_start(store, Some(changed), person.id) == Ok(people.MayStart)
  assert away.grant(store, person.id) == Ok(people.Given)
  assert away.usable_grant(store, Some(changed), person.id) == Ok(people.Absent)
  assert away.usable_grant(store, Some(provider), person.id) == Ok(people.Given)
  assert away.usable_grant(store, None, person.id) == Ok(people.Given)
  test_database.age_word(database, person.id, 5000.0)
  assert away.may_start(store, Some(changed), person.id)
    == Error(people.NotSignedIn)
  // The next call hears the same at once: nobody holds the turn.
  assert away.may_start(store, Some(changed), person.id)
    == Error(people.NotSignedIn)
  assert process.receive(asked, 0) == Error(Nil)
  assert away.may_start(store, Some(provider), person.id) == Ok(people.MayStart)
  assert process.receive(asked, 0) == Ok("refresh-token")
  // A sign-in under the new secret replaces the kept grant.
  let assert Ok(_) = test_database.sign_in(store, changed)
  assert test_database.give(store, changed, person.id) == Ok(Nil)
  assert away.wants_grant(store, Some(changed), person.id) == Ok(False)
  test_database.age_word(database, person.id, 400.0)
  assert away.may_start(store, Some(changed), person.id) == Ok(people.MayStart)
  assert process.receive(asked, 0) == Ok("refresh-token")
}

pub fn the_local_user_needs_no_provider_but_an_unknown_person_cannot_work_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let assert Ok(people.SignedIn(person:, ..)) = people.sign_in_local(store)
  assert away.may_start(store, None, person.id) == Ok(people.MayStart)
  assert away.may_go_on(store, None, person.id) == Ok(True)
  let unknown = test_database.fresh()
  assert away.may_start(store, None, unknown) == Error(people.NotSignedIn)
  assert away.may_go_on(store, None, unknown) == Ok(False)
}

pub fn a_refresh_without_a_new_token_keeps_the_token_even_after_the_word_expires_test() -> Nil {
  use database <- test_database.with_db
  let assert Ok(_) = sql.forget_silence(database)
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let asked = process.new_subject()
  let provider =
    test_database.provider(asked, subject, fn() {
      Ok(ports.Confirmed(subject, "Ada", None, None))
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, provider)
  assert test_database.give(store, provider, person.id) == Ok(Nil)
  use _ <- list.each([Nil, Nil])
  test_database.age_word(database, person.id, 36_001.0)
  assert away.may_start(store, Some(provider), person.id) == Ok(people.MayStart)
  assert process.receive(asked, 0) == Ok("refresh-token")
  assert process.receive(asked, 0) == Error(Nil)
  assert away.may_go_on(store, Some(provider), person.id) == Ok(True)
}

pub fn an_untrusted_refresh_takes_away_the_grant_and_the_word_test() -> Nil {
  use database <- test_database.with_db
  let assert Ok(_) = sql.forget_silence(database)
  let store = people.postgres(database)
  let provider =
    test_database.provider(process.new_subject(), test_database.fresh(), fn() {
      Error(ports.Untrusted("sub_invalid"))
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, provider)
  assert test_database.give(store, provider, person.id) == Ok(Nil)
  test_database.age_word(database, person.id, 5000.0)
  assert away.may_start(store, Some(provider), person.id)
    == Error(people.NotSignedIn)
  assert away.may_go_on(store, Some(provider), person.id) == Ok(False)
  assert away.grant(store, person.id) == Ok(people.Absent)
}

pub fn a_silent_provider_cannot_extend_an_expired_word_test() -> Nil {
  use database <- test_database.with_db
  let assert Ok(_) = sql.forget_silence(database)
  let store = people.postgres(database)
  let asked = process.new_subject()
  let provider =
    test_database.provider(asked, test_database.fresh(), fn() {
      Error(ports.Unanswered("timeout"))
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, provider)
  assert test_database.give(store, provider, person.id) == Ok(Nil)
  test_database.age_word(database, person.id, 36_000.0)
  assert away.may_go_on(store, Some(provider), person.id) == Ok(False)
  assert process.receive(asked, 0) == Ok("refresh-token")
  assert away.grant(store, person.id) == Ok(people.Given)
  let assert Ok(_) = sql.forget_silence(database)
  Nil
}

pub fn no_answer_of_the_database_is_neither_yes_nor_no_test() -> Nil {
  use database <- test_database.with_unavailable
  let store = people.postgres(database)
  assert away.may_start(store, None, "any")
    == Error(people.TryAgain("database"))
  assert away.may_go_on(store, None, "any")
    == Error(people.TryAgain("database"))
  assert away.grant(store, "any") == Error(people.TryAgain("database"))
}

pub fn failure_to_claim_a_grant_goes_no_further_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let provider =
    test_database.provider(process.new_subject(), test_database.fresh(), fn() {
      panic as "unexpected refresh"
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, provider)
  assert test_database.give(store, provider, person.id) == Ok(Nil)
  test_database.age_word(database, person.id, 5000.0)
  let assert Ok(Error(people.Failed("25006 " <> _))) =
    storage.snapshot(database, fn(transaction) {
      away.may_start(
        people.in_transaction(transaction),
        Some(provider),
        person.id,
      )
    })
  assert away.grant(store, person.id) == Ok(people.Given)
}
