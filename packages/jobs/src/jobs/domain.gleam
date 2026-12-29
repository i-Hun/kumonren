//// Rules of the job queue. Pure: no database, clock or process.

import gleam/bool
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// Oban refuses a longer name of a queue.
const queue_limit = 127

const key_limit = 200

/// Time to record the outcome before the job counts as an orphan.
const reserve_ms = 1000

const longest_rescue_pause_ms = 60_000

const longest_pause = 300

/// A job that passed every rule. Only `new_job` can build one.
pub opaque type NewJob {
  NewJob(queue: String, key: String, payload: String, attempts: Int)
}

/// The part of a job that a queue cannot take.
pub type Invalid {
  InvalidQueue
  InvalidKey
  InvalidPayload
  InvalidAttempts
}

/// What the store holds for a key after an insert.
pub type Stored {
  Added
  AlreadyThere(payload: String)
}

/// One attempt to do a job.
pub type Claim {
  Claim(
    queue: String,
    key: String,
    payload: String,
    attempt: Int,
    attempts: Int,
  )
}

/// What a worker says about its attempt.
pub type Outcome {
  Done
  /// Try again later, if an attempt is left.
  Retry(reason: String)
  /// Trying again will not help.
  GiveUp(reason: String)
}

/// Runs the jobs of one queue one by one.
pub type Worker {
  Worker(
    queue: String,
    /// After this time a job of a dead node may go to another one.
    lease_seconds: Int,
    /// How often to look for new jobs.
    idle_ms: Int,
    run: fn(Claim) -> Outcome,
  )
}

/// Oban looks for orphans and for new jobs once for all queues.
pub type Timing {
  Timing(rescue_after_ms: Int, rescue_every_ms: Int, look_every_ms: Int)
}

/// Why no worker is started. It is a mistake in the code, not in the
/// configuration.
pub type InvalidWorkers {
  NoWorkers
  WrongQueueName
  SharedQueue(queue: String)
  LeaseTooShort(queue: String)
  NoPause(queue: String)
}

/// Gives the first part that is not valid.
pub fn new_job(
  queue queue: String,
  key key: String,
  payload payload: String,
  attempts attempts: Int,
) -> Result(NewJob, Invalid) {
  use <- bool.guard(!is_queue(queue), Error(InvalidQueue))
  use <- bool.guard(!is_name(key, key_limit), Error(InvalidKey))
  use <- bool.guard(has_null(payload), Error(InvalidPayload))
  use <- bool.guard(attempts < 1, Error(InvalidAttempts))
  Ok(NewJob(queue:, key:, payload:, attempts:))
}

/// A name that Oban takes.
pub fn queue(job: NewJob) -> String {
  job.queue
}

/// What makes a repeat of the job known.
pub fn key(job: NewJob) -> String {
  job.key
}

/// The text for the worker; the queue never reads it.
pub fn payload(job: NewJob) -> String {
  job.payload
}

/// How often the job may be tried, at least once.
pub fn attempts(job: NewJob) -> Int {
  job.attempts
}

/// An orphan is older than the longest lease, so no attempt that still runs is
/// taken away.
pub fn timing(workers: List(Worker)) -> Result(Timing, InvalidWorkers) {
  case workers {
    [] -> Error(NoWorkers)
    [first, ..others] -> {
      use _queues <- result.map(list.try_fold(workers, [], add_queue))
      let lease_seconds =
        list.fold(others, first.lease_seconds, fn(longest, worker) {
          int.max(longest, worker.lease_seconds)
        })
      let rescue_after_ms = lease_seconds * 1000
      Timing(
        rescue_after_ms:,
        rescue_every_ms: int.min(rescue_after_ms / 2, longest_rescue_pause_ms),
        look_every_ms: list.fold(others, first.idle_ms, fn(shortest, worker) {
          int.min(shortest, worker.idle_ms)
        }),
      )
    }
  }
}

fn add_queue(
  known: List(String),
  worker: Worker,
) -> Result(List(String), InvalidWorkers) {
  let Worker(queue:, lease_seconds:, idle_ms:, ..) = worker
  use <- bool.guard(!is_queue(queue), Error(WrongQueueName))
  use <- bool.guard(list.contains(known, queue), Error(SharedQueue(queue)))
  use <- bool.guard(lease_seconds < 2, Error(LeaseTooShort(queue)))
  use <- bool.guard(idle_ms < 1, Error(NoPause(queue)))
  Ok([queue, ..known])
}

/// For the log of a start that failed.
pub fn describe(invalid: InvalidWorkers) -> String {
  case invalid {
    NoWorkers -> "there is no worker to start"
    WrongQueueName ->
      "a queue needs 1 to 127 characters and cannot be named nil"
    SharedQueue(queue:) -> "two workers of the queue " <> queue
    LeaseTooShort(queue:) ->
      "the worker of the queue "
      <> queue
      <> " needs a lease of at least 2 seconds"
    NoPause(queue:) ->
      "the worker of the queue " <> queue <> " needs a pause of at least 1 ms"
  }
}

/// How long one attempt may take.
pub fn attempt_limit_ms(worker: Worker) -> Int {
  worker.lease_seconds * 1000 - reserve_ms
}

/// Oban dates an attempt before it waits for PostgreSQL to return the claim.
pub fn remaining_ms(limit_ms: Int, elapsed_ms: Int) -> Int {
  int.max(0, limit_ms - int.max(0, elapsed_ms))
}

/// The pause after a failed attempt: 2, 4, 8 seconds and so on, up to five
/// minutes.
pub fn pause_seconds(attempt: Int) -> Int {
  case attempt < 9 {
    True -> int.min(int.bitwise_shift_left(1, attempt), longest_pause)
    False -> longest_pause
  }
}

// Elixir converts the atom nil to an empty string when Oban names a queue.
fn is_queue(queue: String) -> Bool {
  queue != "nil" && is_name(queue, queue_limit)
}

fn is_name(value: String, limit: Int) -> Bool {
  // PostgreSQL counts code points, `string.length` counts visible letters.
  let length = list.length(string.to_utf_codepoints(value))
  length > 0 && length <= limit && !has_null(value)
}

/// PostgreSQL text cannot hold the null character.
fn has_null(value: String) -> Bool {
  string.contains(value, "\u{0000}")
}
