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
select args ->> 'payload' as payload
from jobs.oban_jobs
where queue = $1 and args ->> 'key' = $2;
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
  InsertJobRow(id: Int)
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
  arg_4: String,
  arg_5: Int,
) -> Result(pog.Returned(InsertJobRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    decode.success(InsertJobRow(id:))
  }

  "-- Adds a job once. Nothing is returned when the key is already taken.
insert into jobs.oban_jobs (queue, worker, args, max_attempts)
values ($1, $2, jsonb_build_object('key', $3::text, 'payload', $4::text), $5)
on conflict (queue, (args ->> 'key')) do nothing
returning id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
