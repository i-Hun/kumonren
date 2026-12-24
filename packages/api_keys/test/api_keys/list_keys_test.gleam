import api_keys
import api_keys/db
import gleam/list
import gleam/option.{None, Some}

pub fn the_keys_of_one_owner_or_of_everybody_test() -> Nil {
  use conn <- db.with_db
  let store = api_keys.postgres(conn)
  let owner = api_keys.Person(db.fresh("p"))
  let assert Ok(api_keys.Created(key:, ..)) =
    api_keys.create(
      store,
      owner:,
      name: "ci",
      access: api_keys.Read,
      days: 1,
      by: "ann",
    )
  assert api_keys.keys(store, Some(owner)) == Ok([key])
  let assert Ok(all) = api_keys.keys(store, None)
  assert list.contains(all, key)
}
