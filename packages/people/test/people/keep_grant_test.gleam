import audit
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import people
import people/ports
import people/provider
import people/test_database
import people/test_database/sql
import people/vault
import people_background as away

pub fn an_attempt_is_spent_once_and_keeps_the_token_sealed_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let base =
    test_database.provider(process.new_subject(), subject, fn() {
      panic as "unexpected refresh"
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, base)
  let exchanged = process.new_subject()
  let provider =
    ports.Provider(..base, exchange: fn(code, _) {
      process.send(exchanged, code)
      Ok(test_database.word(subject))
    })
  let attempt = people.new_attempt()
  let state = people.attempt_state(attempt)
  let keep = fn(state) {
    use keep <- away.keep_grant(
      store,
      Some(provider),
      person.id,
      attempt,
      state,
      "code",
    )
    keep(store)
  }
  assert keep("") == Error(people.AttemptRefused)
  assert process.receive(exchanged, 0) == Error(Nil)
  assert keep(state) == Ok(Nil)
  assert keep(state) == Error(people.AttemptRefused)
  assert process.receive(exchanged, 0) == Ok("code")
  assert process.receive(exchanged, 0) == Error(Nil)
  let assert Ok(row) = sql.read_grant_row(database, person.id)
  let assert [sql.ReadGrantRowRow(sealed: Some(sealed), ..)] = row.rows
  assert sealed != <<"refresh-token":utf8>>
  assert vault.open(provider.vault, person.id, sealed) == Ok("refresh-token")
}

pub fn a_grant_must_match_the_signed_in_person_and_have_a_token_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let base =
    test_database.provider(process.new_subject(), subject, fn() {
      panic as "unexpected refresh"
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, base)
  let other =
    ports.Provider(..base, exchange: fn(_, _) {
      Ok(test_database.word("another subject"))
    })
  let foreign = ports.Provider(..base, issuer: "https://another.example")
  let without_token =
    ports.Provider(..base, exchange: fn(_, _) {
      Ok(ports.Confirmed(
        subject:,
        name: "Ada",
        verified_email: None,
        refresh_token: None,
      ))
    })
  assert test_database.give(store, other, person.id)
    == Error(people.ProviderRefused("another person"))
  assert test_database.give(store, foreign, person.id)
    == Error(people.ProviderRefused("another person"))
  assert test_database.give(store, without_token, person.id)
    == Error(people.ProviderRefused("no refresh token"))
  assert away.grant(store, person.id) == Ok(people.Absent)
}

pub fn a_failed_exchange_is_reported_before_looking_up_the_person_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let base =
    test_database.provider(process.new_subject(), subject, fn() {
      panic as "unexpected refresh"
    })
  let silent =
    ports.Provider(..base, exchange: fn(_, _) {
      Error(ports.Unanswered("timeout"))
    })
  let unknown = test_database.fresh()
  assert test_database.give(store, silent, unknown)
    == Error(people.TryAgain("provider: timeout"))
  assert test_database.give(store, base, unknown) == Error(people.UnknownPerson)
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, base)
  assert people.disable(store, person_id: person.id, by: audit.Installation)
    == Ok(Nil)
  assert test_database.give(store, base, person.id)
    == Error(people.PersonDisabled)
}

pub fn a_failed_attempt_write_does_not_exchange_the_code_test() -> Nil {
  use database <- test_database.with_unavailable
  let store = people.postgres(database)
  let base =
    test_database.provider(process.new_subject(), "ada", fn() {
      panic as "unexpected refresh"
    })
  let provider =
    ports.Provider(..base, exchange: fn(_, _) { panic as "unexpected exchange" })
  assert test_database.give(store, provider, "any")
    == Error(people.TryAgain("database"))
}

pub fn offline_access_is_asked_only_where_it_exists_test() -> Nil {
  let scopes = ["openid", "profile"]
  let with = list.append(scopes, ["offline_access"])
  assert provider.grant_scopes(scopes, None) == scopes
  assert provider.grant_scopes(scopes, Some(["openid"])) == scopes
  assert provider.grant_scopes(scopes, Some(["offline_access"])) == with
  assert provider.grant_scopes(with, Some(["offline_access"])) == with
  assert provider.grant_scopes(with, None) == with
}

pub fn only_a_request_that_nobody_chose_is_silent_test() -> Nil {
  assert provider.grant_options([], True) == [#("prompt", "none")]
  assert provider.grant_options([], False) == []
  let params = [#("access_type", "offline"), #("prompt", "consent")]
  assert provider.grant_options(params, False) == params
  assert provider.grant_options(params, True)
    == [#("access_type", "offline"), #("prompt", "none")]
}
