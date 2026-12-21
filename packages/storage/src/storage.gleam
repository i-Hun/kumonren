//// PostgreSQL access shared by every module: the pool, transactions and the
//// one place where driver errors become typed failures.

import gleam/erlang/process.{type Name}
import gleam/result
import gleam/string
import pog

/// Everything that can go wrong in the database, as a caller sees it.
/// Raw driver errors never leave this package.
pub type Failure {
  /// Not executed, or the outcome is unknown. Retry only idempotent work.
  Unavailable
  /// A named constraint refused the change.
  Constraint(name: String)
  /// A defect in our SQL, schema or decoder. Never retry.
  Defect(detail: String)
}

pub type PoolError {
  InvalidDatabaseUrl
}

pub fn pool(
  name: Name(pog.Message),
  url: String,
  size: Int,
) -> Result(pog.Config, PoolError) {
  pog.url_config(name, url)
  |> result.map(pog.pool_size(_, size))
  |> result.replace_error(InvalidDatabaseUrl)
}

pub fn failure(error: pog.QueryError) -> Failure {
  case error {
    pog.QueryTimeout | pog.ConnectionUnavailable -> Unavailable
    pog.ConstraintViolated(constraint:, ..) -> Constraint(constraint)
    pog.PostgresqlError(code:, name:, ..) -> Defect(code <> " " <> name)
    pog.UnexpectedArgumentCount(..) -> Defect("argument count")
    pog.UnexpectedArgumentType(expected:, got:) ->
      Defect("argument type: expected " <> expected <> ", got " <> got)
    pog.UnexpectedResultType(errors) ->
      Defect("result type: " <> string.inspect(errors))
  }
}

/// Runs `work` in one transaction. An `Error` rolls everything back.
/// Never call a model, a tool or any other network service inside `work`.
pub fn transaction(
  db: pog.Connection,
  on_failure to_error: fn(Failure) -> error,
  run work: fn(pog.Connection) -> Result(value, error),
) -> Result(value, error) {
  pog.transaction(db, work)
  |> result.map_error(fn(error) {
    case error {
      pog.TransactionQueryError(error) -> to_error(failure(error))
      pog.TransactionRolledBack(error) -> error
    }
  })
}
