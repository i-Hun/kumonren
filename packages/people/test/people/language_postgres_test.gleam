//// The interface language follows a person, not a browser or a provider.

import gleam/option.{None, Some}
import people
import people/test_database
import pog

fn person(database: pog.Connection) -> String {
  let assert Ok(expected) =
    people.expect(
      database,
      issuer: test_database.issuer,
      subject: test_database.fresh(),
      name: "Ada",
    )
  expected.person_id
}

pub fn languages_of_people_with_the_same_name_are_independent_test() -> Nil {
  use database <- test_database.with_db
  let first = person(database)
  let second = person(database)
  assert people.language(database, first) == Ok(None)
  let save = fn() { people.set_language(database, first, people.Russian) }
  assert test_database.at_once([
      save,
      save,
      fn() { people.set_language(database, second, people.English) },
    ])
    == [Ok(Nil), Ok(Nil), Ok(Nil)]
  assert people.language(database, first) == Ok(Some("ru"))
  assert people.language(database, second) == Ok(Some("en"))
  assert people.set_language(database, first, people.English) == Ok(Nil)
  assert people.language(database, first) == Ok(Some("en"))
}

pub fn a_missing_person_has_no_preference_and_cannot_set_one_test() -> Nil {
  use database <- test_database.with_db
  let unknown = test_database.fresh()
  assert people.language(database, unknown) == Ok(None)
  assert people.set_language(database, unknown, people.Russian)
    == Error(people.UnknownPerson)
}
