//// This module contains the code to run the sql queries defined in
//// `./src/jobs/drop_finished/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A finished job holds its key. It is deleted `$1` seconds after it ended.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_finished(
  db: pog.Connection,
  arg_1: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A finished job holds its key. It is deleted `$1` seconds after it ended.
delete from jobs.oban_jobs
where
  state in ('completed', 'cancelled', 'discarded')
  and coalesce(completed_at, cancelled_at, discarded_at)
  < timezone('UTC', clock_timestamp()) - make_interval(secs => $1);
"
  |> pog.query
  |> pog.parameter(pog.float(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
