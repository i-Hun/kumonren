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
    run_failure = null,
    block_note = case when block_note is not null then '[erased]' end,
    notice_code = null
  where task_id = any($1::text[])
),
cycles as (
  update tasks.cycle set gaps = null, output = null
  where task_id = any($1::text[])
),
handed as (
  delete from tasks.handed where task_id = any($1::text[])
),
tried as (
  delete from tasks.tried where task_id = any($1::text[])
)
update tasks.task
set title = '[erased]', body = '',
  -- A non-null version prevents even a delayed first pin after erasure.
  change_operation = null, change_standing = null, change_state = '', change_version = coalesce(change_version, 0),
  block_note = case when block_note is not null then '[erased]' end,
  block_code = null
where task_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `copy_sessions` query
/// defined in `./src/tasks/erase/sql/copy_sessions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CopySessionsRow {
  CopySessionsRow(session_id: String)
}

/// Runs the `copy_sessions` query
/// defined in `./src/tasks/erase/sql/copy_sessions.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn copy_sessions(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(CopySessionsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(CopySessionsRow(session_id:))
  }

  "select distinct session_id from tasks.thread_delivery where author = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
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
  board_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A whole board with its attempts, plans and links.
with purposes as (
  delete from tasks.purpose_model where board_id = $1
),
backups as (
  delete from tasks.purpose_backup where board_id = $1
),
pins as (
  delete from tasks.model_pin where board_id = $1
),
settings as (
  delete from tasks.board_model where board_id = $1
),
plan_settings as (
  delete from tasks.board_plan where board_id = $1
),
receipts as (
  delete from tasks.board_request where board_id = $1
),
cycles as (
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
  |> pog.parameter(pog.text(board_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `erase_comments` query
/// defined in `./src/tasks/erase/sql/erase_comments.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EraseCommentsRow {
  EraseCommentsRow(session_id: String, sequence: Int)
}

/// Runs the `erase_comments` query
/// defined in `./src/tasks/erase/sql/erase_comments.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_comments(
  db: pog.Connection,
  author: String,
) -> Result(pog.Returned(EraseCommentsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    decode.success(EraseCommentsRow(session_id:, sequence:))
  }

  "with comments as (
  delete from tasks.comment where author = $1 and kind in ('person', 'answer')
)
delete from tasks.thread_delivery where author = $1
returning session_id, sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(author))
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
with origins as (
  delete from tasks.origin where session_id = any($1::text[]) or turn_id = any($2::text[])
),
addresses as (
  delete from tasks.thread_delivery where session_id = any($1::text[])
),
bindings as (
  delete from tasks.thread_run where session_id = any($1::text[])
),
posts as (
  delete from tasks.comment where turn_id = any($2::text[])
),
results as (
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

/// A row you get from running the `lock_discussions` query
/// defined in `./src/tasks/erase/sql/lock_discussions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockDiscussionsRow {
  LockDiscussionsRow(task_id: String)
}

/// No new delivery of a comment that is being erased.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_discussions(
  db: pog.Connection,
  c_author: String,
) -> Result(pog.Returned(LockDiscussionsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    decode.success(LockDiscussionsRow(task_id:))
  }

  "-- No new delivery of a comment that is being erased.
select t.task_id from tasks.task t where exists (
  select 1 from tasks.comment c where c.task_id = t.task_id
    and c.kind in ('person', 'answer') and c.author = $1
) order by t.task_id for update;
"
  |> pog.query
  |> pog.parameter(pog.text(c_author))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `own_runs` query
/// defined in `./src/tasks/erase/sql/own_runs.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OwnRunsRow {
  OwnRunsRow(session_id: String)
}

/// The conversations that the board opened for this person's runs of these
/// cards. A chat that took a card on is not one: it has words of its own.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn own_runs(
  db: pog.Connection,
  arg_1: List(String),
  r_starter: String,
) -> Result(pog.Returned(OwnRunsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(OwnRunsRow(session_id:))
  }

  "-- The conversations that the board opened for this person's runs of these
-- cards. A chat that took a card on is not one: it has words of its own.
select distinct r.session_id
from tasks.thread_run r
join tasks.claim c on c.task_id = r.task_id and c.claim_no = r.claim_no
where r.task_id = any($1::text[]) and r.starter = $2
  and c.worker_id like 'agent/%';
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(r_starter))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
