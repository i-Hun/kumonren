import gleam/string
import identity
import identity/fixtures

/// Computed with `hmac` and `hashlib` of Python: the hub and the launcher have
/// to agree on it across versions.
pub fn the_key_of_a_sandbox_is_fixed_test() -> Nil {
  assert identity.sandbox_key(secret: fixtures.secret, name: "a-1")
    == "c73e05d024e0ccbdcbed6d57d3f1d394bcf9cff574c6d47682af54a5b044e8f4"
}

pub fn another_name_or_secret_gives_another_key_test() -> Nil {
  let key = identity.sandbox_key(secret: fixtures.secret, name: "a-1")
  assert identity.sandbox_key(secret: fixtures.secret, name: "b-1") != key
  assert identity.sandbox_key(secret: fixtures.other_secret, name: "a-1") != key
  assert !string.contains(key, fixtures.secret)
}
