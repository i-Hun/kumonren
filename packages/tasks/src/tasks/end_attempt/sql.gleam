//// This module contains the code to run the sql queries defined in
//// `./src/tasks/end_attempt/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `block_task` query
/// defined in `./src/tasks/end_attempt/sql/block_task.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn block_task(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  block_note: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.task
set status = 'blocked', lease_until = null, block_reason = $2, block_note = $3
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(block_note))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `set_result` query
/// defined in `./src/tasks/end_attempt/sql/set_result.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_result(
  db: pog.Connection,
  task_id: String,
  arg_2: Int,
  result: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.claim
set result = $3
where task_id = $1 and claim_no = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(result))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
