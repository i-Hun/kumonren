//// This module contains the code to run the sql queries defined in
//// `./src/jobs/finish/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `close_job` query
/// defined in `./src/jobs/finish/sql/close_job.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CloseJobRow {
  CloseJobRow(job_key: String)
}

/// Closes the job if this attempt still holds it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_job(
  db: pog.Connection,
  queue: String,
  job_key: String,
  attempt: Int,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(CloseJobRow), pog.QueryError) {
  let decoder = {
    use job_key <- decode.field(0, decode.string)
    decode.success(CloseJobRow(job_key:))
  }

  "-- Closes the job if this attempt still holds it.
update jobs.job
set state = $4, finished_at = now(), last_error = coalesce(nullif($5, ''), last_error)
where queue = $1 and job_key = $2 and attempt = $3 and state = 'open'
returning job_key;
"
  |> pog.query
  |> pog.parameter(pog.text(queue))
  |> pog.parameter(pog.text(job_key))
  |> pog.parameter(pog.int(attempt))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `postpone_job` query
/// defined in `./src/jobs/finish/sql/postpone_job.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PostponeJobRow {
  PostponeJobRow(job_key: String)
}

/// Frees the job after $4 seconds if this attempt still holds it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn postpone_job(
  db: pog.Connection,
  queue: String,
  job_key: String,
  attempt: Int,
  arg_4: Float,
  last_error: String,
) -> Result(pog.Returned(PostponeJobRow), pog.QueryError) {
  let decoder = {
    use job_key <- decode.field(0, decode.string)
    decode.success(PostponeJobRow(job_key:))
  }

  "-- Frees the job after $4 seconds if this attempt still holds it.
update jobs.job
set run_at = now() + make_interval(secs => $4), last_error = $5
where queue = $1 and job_key = $2 and attempt = $3 and state = 'open'
returning job_key;
"
  |> pog.query
  |> pog.parameter(pog.text(queue))
  |> pog.parameter(pog.text(job_key))
  |> pog.parameter(pog.int(attempt))
  |> pog.parameter(pog.float(arg_4))
  |> pog.parameter(pog.text(last_error))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
