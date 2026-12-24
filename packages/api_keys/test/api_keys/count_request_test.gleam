import api_keys
import api_keys/db

pub fn an_owner_has_so_many_requests_in_a_minute_test() -> Nil {
  use conn <- db.with_db
  let store = api_keys.postgres(conn)
  let owner = api_keys.Person(db.fresh("p"))
  assert api_keys.count_request(store, owner, 2) == Ok(Nil)
  assert api_keys.count_request(store, owner, 2) == Ok(Nil)
  let assert Error(api_keys.TooMany(retry_after:)) =
    api_keys.count_request(store, owner, 2)
  assert retry_after >= 1 && retry_after <= 60
  // Another owner has a count of their own.
  assert api_keys.count_request(store, api_keys.Team(db.fresh("t")), 2)
    == Ok(Nil)
}
