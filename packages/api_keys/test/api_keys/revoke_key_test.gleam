import api_keys
import api_keys/db
import gleam/option.{Some}

pub fn a_revoked_key_stops_at_once_test() -> Nil {
  use conn <- db.with_db
  let store = api_keys.postgres(conn)
  let owner = api_keys.Person(db.fresh("p"))
  let make = fn() {
    let assert Ok(created) =
      api_keys.create(
        store,
        owner:,
        name: "ci",
        access: api_keys.Write,
        days: 1,
        by: "ann",
      )
    created
  }
  let one = make()
  let two = make()
  let assert Ok(ended) = api_keys.revoke(store, id: one.key.id, by: "ann")
  assert !ended.live
  assert api_keys.authenticate(store, one.secret) == Error(api_keys.NotFound)
  // A repeat is no error.
  let assert Ok(_) = api_keys.revoke(store, id: one.key.id, by: "ann")
  assert api_keys.revoke(store, id: "none", by: "ann")
    == Error(api_keys.NotFound)
  assert api_keys.authenticate(store, two.secret) == Ok(two.key)
  assert api_keys.revoke_all(store, Some(owner), by: "ann") == Ok(1)
  assert api_keys.authenticate(store, two.secret) == Error(api_keys.NotFound)
}
