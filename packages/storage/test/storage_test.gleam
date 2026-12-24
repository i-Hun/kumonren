import gleam/erlang/process
import gleeunit
import pog
import storage

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn timeout_is_an_unknown_outcome_test() -> Nil {
  assert storage.failure(pog.QueryTimeout) == storage.Unavailable
  assert storage.failure(pog.ConnectionUnavailable) == storage.Unavailable
}

fn refused(code: String) -> storage.Failure {
  storage.failure(pog.PostgresqlError(code:, name: "name", message: "m"))
}

pub fn deadlock_and_shutdown_may_be_tried_again_test() -> Nil {
  assert refused("40P01") == storage.Unavailable
  assert refused("57P01") == storage.Unavailable
  assert refused("08006") == storage.Unavailable
  assert refused("53200") == storage.Unavailable
  assert refused("25P03") == storage.Unavailable
}

pub fn wrong_sql_is_a_defect_test() -> Nil {
  assert refused("42P01") == storage.Defect("42P01 name")
  assert refused("08P01") == storage.Defect("08P01 name")
}

pub fn constraint_keeps_its_name_test() -> Nil {
  let error =
    pog.ConstraintViolated(message: "m", constraint: "one_key", detail: "d")
  assert storage.failure(error) == storage.Constraint("one_key")
}

pub fn invalid_url_is_refused_test() -> Nil {
  let name = process.new_name("storage_test")
  assert storage.pool(name, "not a url", 1) == Error(storage.InvalidDatabaseUrl)
}
