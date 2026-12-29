//// This module contains the code to run the sql queries defined in
//// `./src/tasks/heartbeat/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `extend_lease` query
/// defined in `./src/tasks/heartbeat/sql/extend_lease.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn extend_lease(
  db: pog.Connection,
  task_id: String,
  arg_2: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.task
set lease_until = clock_timestamp() + $2::int * interval '1 second'
where task_id = $1 and status = 'running';
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
