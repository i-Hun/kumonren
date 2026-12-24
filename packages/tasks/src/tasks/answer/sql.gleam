//// This module contains the code to run the sql queries defined in
//// `./src/tasks/answer/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `record_answer` query
/// defined in `./src/tasks/answer/sql/record_answer.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn record_answer(
  db: pog.Connection,
  task_id: String,
  arg_2: Int,
  owner_answer: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.claim
set owner_answer = $3
where task_id = $1 and claim_no = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(owner_answer))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `set_note` query
/// defined in `./src/tasks/answer/sql/set_note.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_note(
  db: pog.Connection,
  task_id: String,
  arg_2: Int,
  note: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.claim
set note = $3
where task_id = $1 and claim_no = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(note))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
