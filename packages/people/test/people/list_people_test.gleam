import gleam/erlang/process
import gleam/list
import gleam/option.{Some}
import gleam/result
import people
import people/db
import people/domain
import people/fake
import people/list_people/handler
import people/ports.{Known}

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
  use db <- db.with_db
  let store = people.postgres(db)
  let subject = db.fresh()
  let provider =
    db.provider(process.new_subject(), subject, fn() { Ok(db.word(subject)) })
  let assert Ok(people.SignedIn(person:, ..)) = db.sign_in(store, provider)
  assert listed(store, person)
    == Ok(people.Listed(person:, status: people.Active))
  let assert Ok(Nil) = people.disable(store, person_id: person.id)
  assert listed(store, person)
    == Ok(people.Listed(person:, status: people.Disabled))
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
      Ok([Known(fake.person, account: domain.Enabled, vouched: Some(1_000_000))])
    })
  let assert Ok([listed]) = handler.handle(store)
  assert listed.status == handler.MustSignIn
}
