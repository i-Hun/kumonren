import audit
import gleam/erlang/process
import gleam/option.{Some}
import people
import people/test_database
import people_background as away
import pog

type Rollback {
  ChangedMyMind
}

/// A person loses access and rights in one step or in none.
pub fn a_rollback_of_the_caller_keeps_the_person_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(people.SignedIn(cookie:, person:)) =
    test_database.sign_in(store, provider)
  let assert Error(pog.TransactionRolledBack(ChangedMyMind)) =
    pog.transaction(database, fn(transaction) {
      let joined = people.in_transaction(transaction)
      let assert Ok(Nil) =
        people.disable(joined, person_id: person.id, by: audit.Installation)
      assert people.is_active(joined, person_id: person.id) == Ok(False)
      Error(ChangedMyMind)
    })
  assert people.is_active(store, person_id: person.id) == Ok(True)
  let assert Ok(_) =
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  Nil
}

pub fn a_rollback_of_the_caller_keeps_the_background_grant_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, provider)
  let id = person.id
  let assert Ok(Nil) = test_database.give(store, provider, id)
  let assert Error(pog.TransactionRolledBack(ChangedMyMind)) =
    pog.transaction(database, fn(transaction) {
      let joined = people.in_transaction(transaction)
      assert away.withdraw_grant(joined, id) == Ok(Nil)
      assert away.grant(joined, id) == Ok(people.Withdrawn)
      Error(ChangedMyMind)
    })
  assert away.grant(store, id) == Ok(people.Given)
}
