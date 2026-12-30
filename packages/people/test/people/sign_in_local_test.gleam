import gleam/option.{None}
import people
import people/test_database

pub fn the_local_user_signs_in_without_a_provider_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let assert Ok(people.SignedIn(person:, cookie:)) = people.sign_in_local(store)
  assert person == people.local_user
  let assert Ok(visit) =
    people.resume_session(store, None, cookie:, unattended: False)
  assert visit.person == people.local_user
}

pub fn no_answer_of_the_database_is_a_refusal_test() -> Nil {
  use database <- test_database.with_unavailable
  let store = people.postgres(database)
  assert people.sign_in_local(store) == Error(people.TryAgain("database"))
}
