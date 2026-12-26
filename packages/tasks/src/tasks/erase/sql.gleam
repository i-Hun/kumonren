//// This module contains the code to run the sql queries defined in
//// `./src/tasks/erase/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The texts of these tasks go. The cards stay on their board.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn blank_tasks(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The texts of these tasks go. The cards stay on their board.
with claims as (
  update tasks.claim
  set result = case when result is not null then '[erased]' end,
    note = case when note is not null then '[erased]' end,
    owner_answer = case when owner_answer is not null then '[erased]' end,
    block_note = case when block_note is not null then '[erased]' end
  where task_id = any($1::text[])
),
cycles as (
  update tasks.cycle set gaps = null, output = null
  where task_id = any($1::text[])
)
update tasks.task
set title = '[erased]', body = '',
  block_note = case when block_note is not null then '[erased]' end
where task_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A whole board with its attempts, plans and links.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_board(
  db: pog.Connection,
  t_board_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A whole board with its attempts, plans and links.
with cycles as (
  delete from tasks.cycle c using tasks.task t
  where c.task_id = t.task_id and t.board_id = $1
),
plans as (
  delete from tasks.plan p using tasks.task t
  where p.task_id = t.task_id and t.board_id = $1
),
claims as (
  delete from tasks.claim c using tasks.task t
  where c.task_id = t.task_id and t.board_id = $1
),
links as (
  delete from tasks.link where board_id = $1
)
delete from tasks.task where board_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// What checks and the judge kept of these conversations and turns.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_evidence(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- What checks and the judge kept of these conversations and turns.
with results as (
  delete from tasks.command_result where turn_id = any($2::text[])
)
update tasks.cycle
set gaps = null, output = null
where session_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
