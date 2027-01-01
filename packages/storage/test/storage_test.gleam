import ffi
import gleam/erlang/process
import gleam/int
import gleam/option.{Some}
import gleam/result
import gleeunit
import pog
import storage
import storage/sql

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

pub fn stale_writer_cannot_report_a_permanent_sql_defect_test() -> Nil {
  assert storage.failure(pog.PostgresqlError(
      code: "K0001",
      name: "unknown",
      message: "stale_epoch",
    ))
    == storage.Unavailable
}

fn address(url: String) -> pog.Config {
  let assert Ok(config) = storage.pool(process.new_name("address"), url, 1)
  config
}

/// A generated password of a managed database often has such characters, and
/// the address writes them as `%` and two digits, as for `psql`.
pub fn an_encoded_login_is_decoded_test() -> Nil {
  let config =
    address("postgres://app%40corp:a%25b%23c%3Fd%2F@db:5433/kumonren%2Done")
  assert config.user == "app@corp"
  assert config.password == Some("a%b#c?d/")
  assert config.host == "db"
  assert config.port == 5433
  assert config.database == "kumonren-one"
}

pub fn the_tls_modes_of_libpq_are_read_test() -> Nil {
  let mode = fn(query) { address("postgres://a:b@db/c" <> query).ssl }
  assert mode("") == pog.SslDisabled
  assert mode("?connect_timeout=5") == pog.SslDisabled
  assert mode("?sslmode=disable") == pog.SslDisabled
  assert mode("?sslmode=allow") == pog.SslDisabled
  assert mode("?sslmode=prefer") == pog.SslUnverified
  assert mode("?sslmode=require&connect_timeout=5") == pog.SslUnverified
  assert mode("?sslmode=verify-ca") == pog.SslVerified
  assert mode("?sslmode=verify-full") == pog.SslVerified
  assert storage.pool(
      process.new_name("address"),
      "postgres://a:b@db/c?sslmode=sometimes",
      1,
    )
    == Error(storage.InvalidDatabaseUrl)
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

/// A probe of the operator has to hear of a lost database before its own
/// timeout, at whatever moment of the interval of the pool it asks.
pub fn a_fail_fast_pool_without_a_database_refuses_soon_test() -> Nil {
  let name = process.new_name("fail_fast_test")
  let assert Ok(config) =
    storage.fail_fast_pool(name, "postgres://nobody@127.0.0.1:1/none", 2)
  let assert Ok(pool) = pog.start(config)
  int.range(from: 0, to: 6, with: Nil, run: fn(_, attempt) {
    process.sleep(attempt * 170)
    let before = ffi.monotonic_ms()
    let refused = sql.savepoint(pool.data)
    let waited = ffi.monotonic_ms() - before
    assert result.map_error(refused, storage.failure)
      == Error(storage.Unavailable)
    assert waited < 1500
  })
  process.send_exit(pool.pid)
}
