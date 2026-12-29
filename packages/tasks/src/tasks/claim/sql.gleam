//// This module contains the code to run the sql queries defined in
//// `./src/tasks/claim/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A key that another task got at the same moment inserts nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_claim(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A key that another task got at the same moment inserts nothing.
insert into tasks.claim (task_id, claim_no, claim_key, worker_id, model, model_source)
values ($1, $2, $3, $4, nullif($5, ''), nullif($6, ''))
on conflict (claim_key) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_key` query
/// defined in `./src/tasks/claim/sql/read_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadKeyRow {
  ReadKeyRow(task_id: String, claim_no: Int, worker_id: String)
}

/// Runs the `read_key` query
/// defined in `./src/tasks/claim/sql/read_key.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_key(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadKeyRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use claim_no <- decode.field(1, decode.int)
    use worker_id <- decode.field(2, decode.string)
    decode.success(ReadKeyRow(task_id:, claim_no:, worker_id:))
  }

  "select task_id, claim_no, worker_id
from tasks.claim
where claim_key = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `start_task` query
/// defined in `./src/tasks/claim/sql/start_task.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type StartTaskRow {
  StartTaskRow(claim_no: Int)
}

/// Runs the `start_task` query
/// defined in `./src/tasks/claim/sql/start_task.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn start_task(
  db: pog.Connection,
  task_id: String,
  arg_2: Int,
) -> Result(pog.Returned(StartTaskRow), pog.QueryError) {
  let decoder = {
    use claim_no <- decode.field(0, decode.int)
    decode.success(StartTaskRow(claim_no:))
  }

  "update tasks.task
set
  status = 'running',
  board_position = case when status = 'running' then board_position end,
  claim_no = claim_no + 1,
  -- Fence the previous attempt, including a new claim by the same worker.
  -- An unpinned task keeps its null version.
  change_version = change_version + 1,
  lease_until = clock_timestamp() + $2::int * interval '1 second'
where task_id = $1
returning claim_no;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
