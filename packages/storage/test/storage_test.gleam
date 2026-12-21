import gleam/erlang/process
import gleeunit
import pog
import storage

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn timeout_is_an_unknown_outcome_test() {
  assert storage.failure(pog.QueryTimeout) == storage.Unavailable
  assert storage.failure(pog.ConnectionUnavailable) == storage.Unavailable
}

pub fn constraint_keeps_its_name_test() {
  let error =
    pog.ConstraintViolated(message: "m", constraint: "one_key", detail: "d")
  assert storage.failure(error) == storage.Constraint("one_key")
}

pub fn invalid_url_is_refused_test() {
  let name = process.new_name("storage_test")
  assert storage.pool(name, "not a url", 1) == Error(storage.InvalidDatabaseUrl)
}
