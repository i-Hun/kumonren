import api_keys
import api_keys/db
import gleam/string

pub fn a_key_is_made_for_its_owner_and_end_date_test() -> Nil {
  use conn <- db.with_db
  let store = api_keys.postgres(conn)
  let owner = api_keys.Person(db.fresh("p"))
  let assert Ok(api_keys.Created(key:, secret:)) =
    api_keys.create(
      store,
      owner:,
      name: "ci",
      access: api_keys.Read,
      days: 30,
      by: "ann",
    )
  assert string.starts_with(secret, api_keys.prefix)
  assert key.owner == owner
  assert key.access == api_keys.Read
  assert key.live
  assert key.expires_at - key.created_at == 30 * 86_400
}

pub fn a_key_needs_a_name_and_a_life_of_at_most_a_year_test() -> Nil {
  use conn <- db.with_db
  let store = api_keys.postgres(conn)
  let make = fn(name, days) {
    api_keys.create(
      store,
      owner: api_keys.Person("ann"),
      name:,
      access: api_keys.Write,
      days:,
      by: "ann",
    )
  }
  assert make("  ", 1) == Error(api_keys.Invalid("name"))
  assert make(string.repeat("a", 101), 1) == Error(api_keys.Invalid("name"))
  assert make("ci", 0) == Error(api_keys.Invalid("days"))
  assert make("ci", 366) == Error(api_keys.Invalid("days"))
}
