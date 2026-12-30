import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import people
import people/ports
import people/test_database

pub fn a_foreign_state_is_rejected_before_storage_or_exchange_test() -> Nil {
  use database <- test_database.with_unavailable
  let store = people.postgres(database)
  let base =
    test_database.provider(process.new_subject(), "ada", fn() {
      panic as "unexpected refresh"
    })
  let provider =
    ports.Provider(..base, exchange: fn(_, _) { panic as "unexpected exchange" })
  let attempt = people.new_attempt()
  let callback = fn(state) {
    people.sign_in_company(
      store,
      provider,
      door: people.Everybody(None),
      attempt:,
      state:,
      code: "code",
      open: fn(_, _) { panic as "unexpected session opening" },
    )
  }
  assert callback(people.attempt_state(people.new_attempt()))
    == Error(people.AttemptRefused)
  assert callback("") == Error(people.AttemptRefused)
  assert callback(people.attempt_state(attempt))
    == Error(people.TryAgain("database"))
}

pub fn a_failed_exchange_spends_the_attempt_without_creating_an_account_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let exchanged = process.new_subject()
  let base =
    test_database.provider(process.new_subject(), subject, fn() {
      panic as "unexpected refresh"
    })
  use #(failure, refusal) <- list.each([
    #(ports.Denied("invalid_grant"), people.ProviderRefused("invalid_grant")),
    #(ports.Untrusted("missing_claim"), people.ProviderRefused("missing_claim")),
    #(ports.Unanswered("timeout"), people.TryAgain("provider: timeout")),
  ])
  let provider =
    ports.Provider(..base, exchange: fn(code, _) {
      process.send(exchanged, code)
      Error(failure)
    })
  let attempt = people.new_attempt()
  let state = people.attempt_state(attempt)
  let callback = fn() {
    people.sign_in_company(
      store,
      provider,
      door: people.Everybody(None),
      attempt:,
      state:,
      code: "code",
      open: fn(_, _) { panic as "unexpected session opening" },
    )
  }
  assert callback() == Error(refusal)
  assert callback() == Error(people.AttemptRefused)
  assert process.receive(exchanged, 0) == Ok("code")
  assert process.receive(exchanged, 0) == Error(Nil)
  let assert Ok(people_list) = people.everybody(store)
  assert !list.any(people_list, fn(listed) { listed.person.subject == subject })
}

pub fn only_a_verified_email_can_name_the_first_administrator_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let email = "ada@example.com"
  let administrator = people.AdministratorEmail(email)
  use #(verified_email, bootstrap, expected) <- list.each([
    #(None, True, Error(people.AwaitingApproval)),
    #(Some("eve@example.com"), True, Error(people.AwaitingApproval)),
    #(Some(email), False, Error(people.AwaitingApproval)),
    #(Some(email), True, Ok(Nil)),
  ])
  let subject = test_database.fresh()
  let base =
    test_database.provider(process.new_subject(), subject, fn() {
      panic as "unexpected refresh"
    })
  let provider =
    ports.Provider(..base, exchange: fn(_, _) {
      Ok(ports.Confirmed(..test_database.word(subject), verified_email:))
    })
  let attempt = people.new_attempt()
  let expected_name = case verified_email == Some(email) {
    True -> Some(administrator)
    False -> None
  }
  let signed_in =
    people.sign_in_company(
      store,
      provider,
      door: people.ApprovedOnly(Some(administrator)),
      attempt:,
      state: people.attempt_state(attempt),
      code: "code",
      open: fn(named, start) {
        assert named == expected_name
        start(store, bootstrap)
      },
    )
  assert result.map(signed_in, fn(session) {
      assert session.person.subject == subject
    })
    == expected
}

/// Only a word about the person is a refusal. The rest is about the settings or
/// the state of the provider, and a made-up word never reaches the log.
pub fn an_error_that_the_browser_brings_back_test() -> Nil {
  assert people.returned_error("access_denied")
    == people.ProviderRefused("access_denied")
  assert people.returned_error("invalid_scope")
    == people.TryAgain("provider: invalid_scope")
  assert people.returned_error("\n<script>")
    == people.TryAgain("provider: unknown_error")
}
