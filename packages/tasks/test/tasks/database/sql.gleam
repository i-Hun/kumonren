//// This module contains the code to run the sql queries defined in
//// `./test/tasks/database/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `completion` query
/// defined in `./test/tasks/database/sql/completion.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CompletionRow {
  CompletionRow(completed_at: String)
}

/// Compare the exact instant before and after a repeated finish or acceptance.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn completion(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(CompletionRow), pog.QueryError) {
  let decoder = {
    use completed_at <- decode.field(0, decode.string)
    decode.success(CompletionRow(completed_at:))
  }

  "-- Compare the exact instant before and after a repeated finish or acceptance.
select coalesce(completed_at::text, '') as completed_at
from tasks.task
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Place a synthetic journal entry on a month boundary. An empty completion is
/// a card finished before the completion time was recorded.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn date_task(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Place a synthetic journal entry on a month boundary. An empty completion is
-- a card finished before the completion time was recorded.
update tasks.task
set created_at = $2::text::timestamptz,
    completed_at = nullif($3::text, '')::timestamptz
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Moves the end of a lease into the past, instead of waiting for it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn expire_lease(
  db: pog.Connection,
  task_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Moves the end of a lease into the past, instead of waiting for it.
update tasks.task
set lease_until = clock_timestamp() - interval '1 second'
where task_id = $1 and status = 'running';
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `force_status` query
/// defined in `./test/tasks/database/sql/force_status.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn force_status(
  db: pog.Connection,
  arg_1: String,
  status: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.task
set status = $2
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(status))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row that a hub from before this column wrote.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_created_review(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A row that a hub from before this column wrote.
update tasks.task
set created_review_required = null
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_task` query
/// defined in `./test/tasks/database/sql/hold_task.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldTaskRow {
  HoldTaskRow(task_id: String)
}

/// Runs the `hold_task` query
/// defined in `./test/tasks/database/sql/hold_task.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_task(
  db: pog.Connection,
  task_id: String,
) -> Result(pog.Returned(HoldTaskRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    decode.success(HoldTaskRow(task_id:))
  }

  "select task_id
from tasks.task
where task_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Many waiting children of one task at once, without a call for each.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_children(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Many waiting children of one task at once, without a call for each.
with child as (
  insert into tasks.task (
    task_id, board_id, title, body, review_required, created_parents, status
  )
  select $1::text || '/' || number, $2::text, 'Title', '', false, '{}', 'todo'
  from generate_series(1, $3::int) as number
  returning task_id, board_id
)
insert into tasks.link (parent_id, child_id, board_id)
select $1::text, child.task_id, child.board_id
from child;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
