//// This module contains the code to run the sql queries defined in
//// `./src/jobs/enqueue/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_job` query
/// defined in `./src/jobs/enqueue/sql/find_job.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindJobRow {
  FindJobRow(payload: String)
}

/// The payload stored earlier under this key.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_job(
  db: pog.Connection,
  queue: String,
  arg_2: String,
) -> Result(pog.Returned(FindJobRow), pog.QueryError) {
  let decoder = {
    use payload <- decode.field(0, decode.string)
    decode.success(FindJobRow(payload:))
  }

  "-- The payload stored earlier under this key.
select payload
from jobs.job
where queue = $1 and job_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(queue))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `insert_job` query
/// defined in `./src/jobs/enqueue/sql/insert_job.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type InsertJobRow {
  InsertJobRow(job_key: String)
}

/// Adds a job once. Nothing is returned when the key is already taken.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_job(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: Int,
) -> Result(pog.Returned(InsertJobRow), pog.QueryError) {
  let decoder = {
    use job_key <- decode.field(0, decode.string)
    decode.success(InsertJobRow(job_key:))
  }

  "-- Adds a job once. Nothing is returned when the key is already taken.
insert into jobs.job (queue, job_key, payload, attempt_limit)
values ($1, $2, $3, $4)
on conflict (queue, job_key) do nothing
returning job_key;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
