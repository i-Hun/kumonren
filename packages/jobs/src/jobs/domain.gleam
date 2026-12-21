//// Rules of the job queue. Pure: no database, clock or process.

import gleam/bool
import gleam/int
import gleam/string

const name_limit = 200

const longest_pause = 300

/// A job that passed every rule. Only `new_job` can build one.
pub opaque type NewJob {
  NewJob(queue: String, key: String, payload: String, attempts: Int)
}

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

/// One attempt to do a job. `attempt` proves who holds the job.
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

/// How the attempt ends in the store.
pub type Ending {
  Close(state: State, error: String)
  Postpone(seconds: Int, error: String)
}

pub type State {
  Succeeded
  Failed
}

pub fn new_job(
  queue queue: String,
  key key: String,
  payload payload: String,
  attempts attempts: Int,
) -> Result(NewJob, Invalid) {
  use <- bool.guard(!is_name(queue), Error(InvalidQueue))
  use <- bool.guard(!is_name(key), Error(InvalidKey))
  use <- bool.guard(has_null(payload), Error(InvalidPayload))
  use <- bool.guard(attempts < 1, Error(InvalidAttempts))
  Ok(NewJob(queue:, key:, payload:, attempts:))
}

pub fn queue(job: NewJob) -> String {
  job.queue
}

pub fn key(job: NewJob) -> String {
  job.key
}

pub fn payload(job: NewJob) -> String {
  job.payload
}

pub fn attempts(job: NewJob) -> Int {
  job.attempts
}

pub fn ending(claim: Claim, outcome: Outcome) -> Ending {
  case outcome {
    Done -> Close(Succeeded, "")
    GiveUp(reason:) -> Close(Failed, reason)
    Retry(reason:) if claim.attempt >= claim.attempts -> Close(Failed, reason)
    Retry(reason:) -> Postpone(pause(claim.attempt), reason)
  }
}

/// 2, 4, 8 seconds and so on, up to five minutes.
fn pause(attempt: Int) -> Int {
  case attempt < 9 {
    True -> int.min(int.bitwise_shift_left(1, attempt), longest_pause)
    False -> longest_pause
  }
}

fn is_name(value: String) -> Bool {
  let length = string.length(value)
  length > 0 && length <= name_limit && !has_null(value)
}

/// PostgreSQL text cannot hold the null character.
fn has_null(value: String) -> Bool {
  string.contains(value, "\u{0000}")
}
