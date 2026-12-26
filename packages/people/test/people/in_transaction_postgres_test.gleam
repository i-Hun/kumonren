import audit
import gleam/erlang/process
import gleam/option.{Some}
import people
import people/db
import pog

type Rollback {
  ChangedMyMind
}

/// A person loses access and rights in one step or in none.
pub fn a_rollback_of_the_caller_keeps_the_person_test() -> Nil {
  use db <- db.with_db
  let store = people.postgres(db)
  let subject = db.fresh()
  let provider =
    db.provider(process.new_subject(), subject, fn() { Ok(db.word(subject)) })
  let assert Ok(people.SignedIn(cookie:, person:)) = db.sign_in(store, provider)
  let assert Error(pog.TransactionRolledBack(ChangedMyMind)) =
    pog.transaction(db, fn(tx) {
      let joined = people.in_transaction(tx)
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
