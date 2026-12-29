import audit
import gleam/erlang/process
import gleam/float
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/time/duration
import gleam/time/timestamp
import people
import people/domain
import people/fake
import people/list_people/handler
import people/ports
import people/test_database

pub fn no_answer_is_not_an_empty_list_test() -> Nil {
  use error <- list.each([ports.StoreUnavailable, ports.StoreDefect("broken")])
  let store =
    ports.Store(..fake.store(process.new_subject()), list_people: fn() {
      Error(error)
    })
  assert handler.handle(store) == Error(error)
}

/// Whoever is shut out by mistake must be found again.
pub fn a_disabled_person_stays_on_the_list_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let subject = test_database.fresh()
  let provider =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let assert Ok(people.SignedIn(person:, ..)) =
    test_database.sign_in(store, provider)
  let assert Ok(first) = listed(store, person)
  assert first.status == people.Active
  let age = timestamp.difference(first.created_at, timestamp.system_time())
  assert float.absolute_value(duration.to_seconds(age)) <. 60.0
  let assert Ok(Nil) =
    people.disable(store, person_id: person.id, by: audit.Installation)
  assert listed(store, person)
    == Ok(people.Listed(..first, status: people.Disabled))
}

type NotListed {
  NotListed
}

fn listed(
  store: people.Store,
  person: people.Person,
) -> Result(people.Listed, NotListed) {
  let assert Ok(everybody) = people.everybody(store)
  list.find(everybody, fn(listed) { listed.person.id == person.id })
  |> result.replace_error(NotListed)
}

pub fn an_old_word_of_the_provider_is_not_active_test() -> Nil {
  let store =
    ports.Store(..fake.store(process.new_subject()), list_people: fn() {
      Ok([fake.known(fake.person, domain.Admitted, Some(1_000_000))])
    })
  let assert Ok([listed]) = handler.handle(store)
  assert listed.status == handler.MustSignIn
}
