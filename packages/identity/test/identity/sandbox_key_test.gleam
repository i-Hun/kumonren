import gleam/string
import identity
import identity/fixtures

/// Computed with `hmac` and `hashlib` of Python: the hub and the launcher have
/// to agree on it across versions.
pub fn the_key_of_a_sandbox_is_fixed_test() -> Nil {
  assert identity.sandbox_key(secret: fixtures.secret, name: "a-1")
    == "9540f9825496730227e520073145c6bc997b50ad5373d00d64e091c1503e08a8"
}

pub fn another_name_or_secret_gives_another_key_test() -> Nil {
  let key = identity.sandbox_key(secret: fixtures.secret, name: "a-1")
  assert identity.sandbox_key(secret: fixtures.secret, name: "b-1") != key
  assert identity.sandbox_key(secret: fixtures.other_secret, name: "a-1") != key
  assert !string.contains(key, fixtures.secret)
}
