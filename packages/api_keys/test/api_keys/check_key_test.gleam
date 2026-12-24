import api_keys
import api_keys/db
import gleam/string
import pog

pub fn only_the_secret_of_a_working_key_is_taken_test() -> Nil {
  use conn <- db.with_db
  let store = api_keys.postgres(conn)
  let assert Ok(api_keys.Created(key:, secret:)) =
    api_keys.create(
      store,
      owner: api_keys.Team(db.fresh("t")),
      name: "bot",
      access: api_keys.Write,
      days: 1,
      by: "ann",
    )
  assert api_keys.authenticate(store, secret) == Ok(key)
  assert api_keys.working(store, key.id) == Ok(key)
  assert api_keys.authenticate(store, secret <> "a") == Error(api_keys.NotFound)
  let principal = api_keys.principal(key)
  assert string.starts_with(principal, "service-")
  assert api_keys.key_of_principal(principal) == Ok(key.id)
  assert api_keys.key_of_principal("local") == Error(Nil)
  // Past its end date.
  let assert Ok(_) =
    pog.query(
      "update api_keys.key set expires_at = clock_timestamp() where id = $1",
    )
    |> pog.parameter(pog.text(key.id))
    |> pog.execute(conn)
  assert api_keys.authenticate(store, secret) == Error(api_keys.NotFound)
  assert api_keys.working(store, key.id) == Error(api_keys.NotFound)
}
