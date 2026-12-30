import people
import people/secret
import people/test_database

pub fn a_session_that_may_live_on_is_not_a_success_test() -> Nil {
  use database <- test_database.with_unavailable
  let store = people.postgres(database)
  let cookie = secret.to_text(secret.new())
  assert people.sign_out(store, cookie:) == Error(people.TryAgain("database"))
  assert people.sign_out(store, cookie: "not a cookie") == Ok(Nil)
}
