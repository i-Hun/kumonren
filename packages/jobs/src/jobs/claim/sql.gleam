//// This module contains the code to run the sql queries defined in
//// `./src/jobs/claim/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `claim_job` query
/// defined in `./src/jobs/claim/sql/claim_job.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ClaimJobRow {
  ClaimJobRow(
    job_key: String,
    payload: String,
    attempt: Int,
    attempt_limit: Int,
  )
}

/// Takes the oldest free job for $2 seconds. Two workers never get the same one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn claim_job(
  db: pog.Connection,
  queue: String,
  arg_2: Float,
) -> Result(pog.Returned(ClaimJobRow), pog.QueryError) {
  let decoder = {
    use job_key <- decode.field(0, decode.string)
    use payload <- decode.field(1, decode.string)
    use attempt <- decode.field(2, decode.int)
    use attempt_limit <- decode.field(3, decode.int)
    decode.success(ClaimJobRow(job_key:, payload:, attempt:, attempt_limit:))
  }

  "-- Takes the oldest free job for $2 seconds. Two workers never get the same one.
update jobs.job as job
set attempt = job.attempt + 1,
    run_at = now() + make_interval(secs => $2)
from (
  select queue, job_key
  from jobs.job
  where queue = $1 and state = 'open' and run_at <= now() and attempt < attempt_limit
  order by run_at, job_key
  limit 1
  for update skip locked
) as due
where job.queue = due.queue and job.job_key = due.job_key
returning job.job_key, job.payload, job.attempt, job.attempt_limit;
"
  |> pog.query
  |> pog.parameter(pog.text(queue))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Closes jobs whose last allowed attempt ran out of its lease.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_exhausted(
  db: pog.Connection,
  queue: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Closes jobs whose last allowed attempt ran out of its lease.
update jobs.job as job
set state = 'failed',
    finished_at = now(),
    last_error = coalesce(job.last_error, 'the lease of the last attempt ran out')
from (
  select queue, job_key
  from jobs.job
  where queue = $1 and state = 'open' and run_at <= now() and attempt >= attempt_limit
  for update skip locked
) as dead
where job.queue = dead.queue and job.job_key = dead.job_key;
"
  |> pog.query
  |> pog.parameter(pog.text(queue))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
