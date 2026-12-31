import audit
import people
import people/test_database

pub fn the_local_user_stays_even_when_the_database_is_unavailable_test() -> Nil {
  use database <- test_database.with_unavailable
  let store = people.postgres(database)
  assert people.disable(
      store,
      person_id: people.local_user.id,
      by: audit.Person("eve"),
    )
    == Error(people.LocalUser)
  assert people.enable(
      store,
      person_id: people.local_user.id,
      by: audit.Person("eve"),
    )
    == Error(people.LocalUser)
}
