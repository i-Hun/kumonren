//// PostgreSQL access shared by every module: the pool, transactions and the
//// one place where driver errors become typed failures.

import ffi
import gleam/bool
import gleam/erlang/process.{type Name}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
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
  address(name, url)
  |> result.map(fn(config) {
    config
    |> pog.pool_size(size)
    |> pog.queue_target(queue_target_ms)
    |> pog.queue_interval(queue_interval_ms)
  })
}

/// The driver takes the login as the address writes it, and knows neither all
/// modes of `sslmode` nor other parameters, so both are read here. A mode that
/// may go on without TLS is read as one that does or does not use it: the
/// driver cannot try both.
fn address(
  name: Name(pog.Message),
  url: String,
) -> Result(pog.Config, PoolError) {
  // libpq, which `migrate.sh` uses, reads on after `#`, and `uri.parse` would
  // drop a request for TLS written there.
  use <- bool.guard(string.contains(url, "#"), Error(InvalidDatabaseUrl))
  use parsed <- result.try(
    uri.parse(url) |> result.replace_error(InvalidDatabaseUrl),
  )
  use ssl <- result.try(tls(parsed.query))
  // Not rebuilt from `parsed`: that drops the brackets of an IPv6 host.
  use config <- result.try(
    pog.url_config(name, url |> before("?"))
    |> result.replace_error(InvalidDatabaseUrl),
  )
  use user <- result.try(decoded(config.user))
  use database <- result.try(decoded(config.database))
  use password <- result.map(case config.password {
    Some(password) -> decoded(password) |> result.map(Some)
    None -> Ok(None)
  })
  pog.Config(..config, ssl:, user:, password:, database:)
}

fn before(text: String, mark: String) -> String {
  case string.split_once(text, mark) {
    Ok(#(head, _)) -> head
    Error(Nil) -> text
  }
}

fn tls(query: Option(String)) -> Result(pog.Ssl, PoolError) {
  use parameters <- result.try(
    uri.parse_query(option.unwrap(query, ""))
    |> result.replace_error(InvalidDatabaseUrl),
  )
  // libpq takes the last of two modes: refuse rather than pick one.
  case list.unique(list.key_filter(parameters, "sslmode")) {
    [] ->
      without_tls(parameters, fn(name) {
        string.starts_with(string.lowercase(name), "ssl")
      })
    [mode] ->
      case mode {
        "disable" | "allow" ->
          without_tls(parameters, fn(name) {
            string.lowercase(name) == "sslmode" && name != "sslmode"
          })
        "prefer" | "require" -> unverified(parameters)
        "verify-ca" | "verify-full" -> Ok(pog.SslVerified)
        _ -> Error(InvalidDatabaseUrl)
      }
    _ -> Error(InvalidDatabaseUrl)
  }
}

/// With a root certificate libpq, which `migrate.sh` uses, verifies the
/// server in these modes too. The hub does not read the file.
fn unverified(
  parameters: List(#(String, String)),
) -> Result(pog.Ssl, PoolError) {
  let root =
    list.any(parameters, fn(parameter) {
      string.lowercase(parameter.0) == "sslrootcert"
    })
  case root {
    True -> Error(InvalidDatabaseUrl)
    False -> Ok(pog.SslUnverified)
  }
}

/// A request for TLS that we do not read must not end in plain text.
fn without_tls(
  parameters: List(#(String, String)),
  unread: fn(String) -> Bool,
) -> Result(pog.Ssl, PoolError) {
  let asks =
    list.any(parameters, fn(parameter) {
      let name = string.lowercase(parameter.0)
      list.contains(["ssl", "requiressl", "channel_binding"], name)
      || unread(parameter.0)
    })
  case asks {
    True -> Error(InvalidDatabaseUrl)
    False -> Ok(pog.SslDisabled)
  }
}

fn decoded(part: String) -> Result(String, PoolError) {
  // `percent_decode` keeps a `%` cut short at the end as it is written.
  let whole =
    string.split(part, "%")
    |> list.drop(1)
    |> list.all(fn(rest) { string.length(rest) >= 2 })
  case whole, uri.percent_decode(part) {
    True, Ok(text) -> Ok(text)
    _, _ -> Error(InvalidDatabaseUrl)
  }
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
  address(name, url)
  |> result.map(fn(config) {
    config
    |> pog.pool_size(size)
    |> pog.queue_interval(fail_fast_interval_ms)
  })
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
    // A former hub has lost the right to write. Retry on the new leader.
    "K0001" -> True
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

type Check =
  fn(pog.Connection) -> Result(Nil, pog.QueryError)

/// Binds the whole VM to this election. Requests may run before, without a check:
/// each is one transaction, safe beside any other hub. Start the work of a leader
/// only afterwards. Never replace the check: a new tenure needs a fresh VM.
pub fn install_writer(name: String, check: Check) -> Nil {
  ffi.install_writer(name, check)
}

fn writer() -> Option(#(String, Check)) {
  ffi.writer()
}

/// Also tag connections opened by the job library itself.
pub fn writer_name() -> String {
  case writer() {
    Some(#(name, _)) -> name
    None -> "kumonren_jobs"
  }
}

/// A single mutating query that may be called with a pool. Join the caller's
/// already fenced transaction, or start one before calling the generated query.
/// A hub that does not lead, tools and tests retain native autocommit.
pub fn write(
  database: pog.Connection,
  query: fn(pog.Connection) -> Result(value, pog.QueryError),
) -> Result(value, pog.QueryError) {
  case ffi.joined(database), writer() {
    True, _ | False, None -> query(database)
    False, Some(#(_, check)) ->
      run(database, fn(error) { error }, fn(transaction) {
        use _ <- result.try(check(transaction))
        query(transaction)
      })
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
  database: pog.Connection,
  on_failure to_error: fn(Failure) -> error,
  run work: fn(pog.Connection) -> Result(value, error),
) -> Result(value, error) {
  case ffi.joined(database) {
    True -> part(database, to_error, work)
    False -> begun(database, to_error, work)
  }
}

/// Read related records at one point in time. Pass a pool: isolation must
/// be set at the start of a new transaction, before the first query.
pub fn snapshot(
  database: pog.Connection,
  read: fn(pog.Connection) -> value,
) -> Result(value, Failure) {
  // A writer fence would query and lock before SET TRANSACTION. The database
  // instead enforces read-only access for the entire snapshot.
  use tx <- run(database, failure)
  use _ <- result.map(sql.read_snapshot(tx) |> result.map_error(failure))
  read(tx)
}

/// A transaction that may take longer than five seconds, for a command of an
/// operator or a change of the company directory. `db` is a pool, and `work` may use every function that takes
/// a connection: their transactions become parts of this one.
pub fn long_transaction(
  database: pog.Connection,
  on_failure to_error: fn(Failure) -> error,
  run work: fn(pog.Connection) -> Result(value, error),
) -> Result(value, error) {
  ffi.held(database, begun(_, to_error, work))
  |> result.map_error(fn(_) { to_error(Unavailable) })
  |> result.flatten
}

fn part(
  transaction: pog.Connection,
  to_error: fn(Failure) -> error,
  work: fn(pog.Connection) -> Result(value, error),
) -> Result(value, error) {
  let done = fn(returned: Result(pog.Returned(Nil), pog.QueryError)) {
    result.map_error(returned, fn(error) { to_error(failure(error)) })
  }
  use _ <- result.try(done(sql.savepoint(transaction)))
  case work(transaction) {
    Ok(value) -> {
      use _ <- result.map(done(sql.release_savepoint(transaction)))
      value
    }
    Error(error) -> {
      use _ <- result.try(done(sql.rollback_to_savepoint(transaction)))
      use _ <- result.try(done(sql.release_savepoint(transaction)))
      Error(error)
    }
  }
}

fn begun(
  database: pog.Connection,
  to_error: fn(Failure) -> error,
  work: fn(pog.Connection) -> Result(value, error),
) -> Result(value, error) {
  let failed = fn(error) { to_error(failure(error)) }
  use transaction <- run(database, failed)
  case writer() {
    None -> work(transaction)
    Some(#(_, check)) -> {
      use _ <- result.try(check(transaction) |> result.map_error(failed))
      work(transaction)
    }
  }
}

fn run(
  database: pog.Connection,
  to_error: fn(pog.QueryError) -> error,
  work: fn(pog.Connection) -> Result(value, error),
) -> Result(value, error) {
  use outcome <- result.try(
    ffi.connected(work, fn(callback) { pog.transaction(database, callback) })
    |> result.map_error(fn(_) { to_error(pog.ConnectionUnavailable) }),
  )
  outcome
  |> result.map_error(fn(error) {
    case error {
      pog.TransactionQueryError(error) -> to_error(error)
      pog.TransactionRolledBack(error) -> error
    }
  })
}
