//// Runs jobs with Oban. It takes and closes them itself, through connections
//// of its own.

import ffi
import gleam/erlang/process
import gleam/list
import gleam/option
import gleam/otp/actor
import gleam/result
import jobs/domain.{type Worker, Claim, Done, GiveUp, Retry}
import pog
import storage

const connections = 5

/// Why the workers did not start.
type StartError {
  WrongWorkers(domain.InvalidWorkers)
  /// Never told with the URL: it holds a password.
  InvalidDatabaseUrl
  /// Oban refused to start.
  QueuesNotStarted(reason: String)
}

/// Fails when the workers or the URL are not valid. The reason never holds the
/// URL.
pub fn start(
  instance: String,
  database_url: String,
  workers: List(Worker),
) -> actor.StartResult(Nil) {
  let started = {
    use timing <- result.try(
      domain.timing(workers) |> result.map_error(WrongWorkers),
    )
    use database <- result.try(
      database(database_url) |> result.replace_error(InvalidDatabaseUrl),
    )
    let domain.Timing(rescue_after_ms:, rescue_every_ms:, look_every_ms:) =
      timing
    let plan =
      ffi.QueuePlan(
        application_name: storage.writer_name(),
        connections:,
        rescue_after_ms:,
        rescue_every_ms:,
        look_every_ms:,
        pause: domain.pause_seconds,
      )
    ffi.start_queues(instance, database, plan, list.map(workers, queue))
    |> result.map_error(fn(failure) {
      QueuesNotStarted(ffi.queue_start_failure_to_string(failure))
    })
  }
  case started {
    Ok(pid) -> Ok(actor.Started(pid:, data: Nil))
    Error(error) -> Error(actor.InitFailed(start_error_to_string(error)))
  }
}

fn start_error_to_string(error: StartError) -> String {
  case error {
    WrongWorkers(invalid) -> domain.describe(invalid)
    InvalidDatabaseUrl -> "the URL of the database is not valid"
    QueuesNotStarted(reason:) -> reason
  }
}

fn queue(worker: Worker) -> ffi.Queue {
  let limit_ms = domain.attempt_limit_ms(worker)
  use job <- ffi.Queue(name: worker.queue, remaining_ms: domain.remaining_ms(
    limit_ms,
    _,
  ))
  let ffi.QueueJob(key:, payload:, attempt:, attempts:) = job
  case
    worker.run(Claim(queue: worker.queue, key:, payload:, attempt:, attempts:))
  {
    Done -> ffi.Completed
    Retry(reason:) -> ffi.Repeat(reason)
    GiveUp(reason:) -> ffi.Stop(reason)
  }
}

/// `storage` reads the URL, so both pools understand it in the same way.
pub fn database(url: String) -> Result(ffi.QueueDatabase, storage.PoolError) {
  use config <- result.map(storage.pool(
    process.new_name("jobs_address"),
    url,
    connections,
  ))
  ffi.QueueDatabase(
    host: config.host,
    port: config.port,
    name: config.database,
    user: config.user,
    password: option.unwrap(config.password, ""),
    tls: case config.ssl {
      pog.SslVerified -> ffi.TlsVerified
      pog.SslUnverified -> ffi.TlsUnverified
      pog.SslDisabled -> ffi.TlsOff
    },
  )
}
