//// PostgreSQL access shared by every module: the pool, transactions and the
//// one place where driver errors become typed failures.

import ffi
import gleam/erlang/process.{type Name}
import gleam/result
import gleam/string
import pog
import storage/sql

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

/// The URL is not told, because it holds a password.
pub type PoolError {
  InvalidDatabaseUrl
}

/// How long callers may wait for a connection before the pool calls itself slow.
/// The 50 ms of the driver are far less than any caller of ours waits, so a peak
/// of a second made them fail. With one second it only makes them wait. When
/// nobody got a connection sooner for a whole interval, whoever has waited twice
/// the target is refused with `Unavailable`: under a real overload that is two
/// to four seconds, before the five after which the driver cuts a transaction.
const queue_target_ms = 1000

const queue_interval_ms = 1000

/// Only the settings: nothing connects before the pool is started.
pub fn pool(
  name: Name(pog.Message),
  url: String,
  size: Int,
) -> Result(pog.Config, PoolError) {
  pog.url_config(name, url)
  |> result.map(fn(config) {
    config
    |> pog.pool_size(size)
    |> pog.queue_target(queue_target_ms)
    |> pog.queue_interval(queue_interval_ms)
  })
  |> result.replace_error(InvalidDatabaseUrl)
}

/// The driver refuses a caller of a pool without connections only at the third
/// tick of its queue, so its own second would take about three.
const fail_fast_interval_ms = 250

/// `pool` for whoever asks whether the database answers: a caller without a
/// connection is refused within a second.
pub fn fail_fast_pool(
  name: Name(pog.Message),
  url: String,
  size: Int,
) -> Result(pog.Config, PoolError) {
  pog.url_config(name, url)
  |> result.map(fn(config) {
    config
    |> pog.pool_size(size)
    |> pog.queue_interval(fail_fast_interval_ms)
  })
  |> result.replace_error(InvalidDatabaseUrl)
}

/// A lost connection and a refusal of the moment, such as a deadlock, are
/// `Unavailable`. Nothing else may be repeated.
pub fn failure(error: pog.QueryError) -> Failure {
  case error {
    pog.QueryTimeout | pog.ConnectionUnavailable -> Unavailable
    pog.ConstraintViolated(constraint:, ..) -> Constraint(constraint)
    pog.PostgresqlError(code:, name:, ..) ->
      case is_temporary(code) {
        True -> Unavailable
        False -> Defect(code <> " " <> name)
      }
    pog.UnexpectedArgumentCount(..) -> Defect("argument count")
    pog.UnexpectedArgumentType(expected:, got:) ->
      Defect("argument type: expected " <> expected <> ", got " <> got)
    pog.UnexpectedResultType(errors) ->
      Defect("result type: " <> string.inspect(errors))
  }
}

/// PostgreSQL refused the work because of the moment, not because of the query.
fn is_temporary(code: String) -> Bool {
  case code {
    // Both sides disagree on the protocol: a defect.
    "08P01" -> False
    // Lost connection.
    "08" <> _ -> True
    // Two transactions met: serialization failure, deadlock, lock timeout.
    "40001" | "40P01" | "55P03" -> True
    // No connection, memory or disk left.
    "53" <> _ -> True
    // A timeout of the statement, the transaction or an idle session.
    "57014" | "25P03" | "25P04" | "57P05" -> True
    // Shutdown or start of the server.
    "57P01" | "57P02" | "57P03" -> True
    _ -> False
  }
}

/// Runs `work` in one transaction. An `Error` rolls everything back, and so
/// does the death of the calling process. After five seconds the pool cuts the
/// connection and the result is `Unavailable`.
///
/// With the connection of an open transaction, `work` is a part of it: an
/// `Error` undoes what `work` wrote and nothing else, and what it wrote stays
/// only if the whole transaction commits.
/// Never call a model, a tool or any other network service inside `work`.
pub fn transaction(
  db: pog.Connection,
  on_failure to_error: fn(Failure) -> error,
  run work: fn(pog.Connection) -> Result(value, error),
) -> Result(value, error) {
  case ffi.joined(db) {
    True -> part(db, to_error, work)
    False -> begun(db, to_error, work)
  }
}

/// A transaction that may take longer than five seconds, for a command that an
/// operator runs. `db` is a pool, and `work` may use every function that takes
/// a connection: their transactions become parts of this one.
pub fn long_transaction(
  db: pog.Connection,
  on_failure to_error: fn(Failure) -> error,
  run work: fn(pog.Connection) -> Result(value, error),
) -> Result(value, error) {
  ffi.held(db, begun(_, to_error, work))
  |> result.map_error(fn(_) { to_error(Unavailable) })
  |> result.flatten
}

fn part(
  tx: pog.Connection,
  to_error: fn(Failure) -> error,
  work: fn(pog.Connection) -> Result(value, error),
) -> Result(value, error) {
  let done = fn(returned: Result(pog.Returned(Nil), pog.QueryError)) {
    result.map_error(returned, fn(error) { to_error(failure(error)) })
  }
  use _ <- result.try(done(sql.savepoint(tx)))
  case work(tx) {
    Ok(value) -> {
      use _ <- result.map(done(sql.release_savepoint(tx)))
      value
    }
    Error(error) -> {
      use _ <- result.try(done(sql.rollback_to_savepoint(tx)))
      use _ <- result.try(done(sql.release_savepoint(tx)))
      Error(error)
    }
  }
}

fn begun(
  db: pog.Connection,
  to_error: fn(Failure) -> error,
  work: fn(pog.Connection) -> Result(value, error),
) -> Result(value, error) {
  use outcome <- result.try(
    ffi.connected(work, fn(callback) { pog.transaction(db, callback) })
    |> result.map_error(fn(_) { to_error(Unavailable) }),
  )
  outcome
  |> result.map_error(fn(error) {
    case error {
      pog.TransactionQueryError(error) -> to_error(failure(error))
      pog.TransactionRolledBack(error) -> error
    }
  })
}
