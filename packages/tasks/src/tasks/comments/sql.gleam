//// This module contains the code to run the sql queries defined in
//// `./src/tasks/comments/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Runs the `delete_comment` query
/// defined in `./src/tasks/comments/sql/delete_comment.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_comment(
  db: pog.Connection,
  task_id: String,
  comment_id: String,
  author: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from tasks.comment
where task_id = $1 and comment_id = $2 and author = $3 and kind = 'person';
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(comment_id))
  |> pog.parameter(pog.text(author))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `edit_comment` query
/// defined in `./src/tasks/comments/sql/edit_comment.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn edit_comment(
  db: pog.Connection,
  task_id: String,
  comment_id: String,
  author: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.comment
set body = $4, version = version + 1
where task_id = $1 and comment_id = $2 and author = $3 and kind = 'person';
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(comment_id))
  |> pog.parameter(pog.text(author))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Preserve the first text's identity, even across later edits. The member
/// who scheduled a start agreed to the previous card, not its replacement.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn edit_task(
  db: pog.Connection,
  task_id: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Preserve the first text's identity, even across later edits. The member
-- who scheduled a start agreed to the previous card, not its replacement.
with unschedule as (
  update tasks.plan
  set start_at = null, start_by = null, start_claim = null,
    start_note = 'the task changed, schedule the start again'
  where task_id = $1 and start_at is not null
    -- A personal card keeps its time: without one it would start at once.
    and not exists (
      select 1 from tasks.task t
      where t.task_id = $1 and t.board_id like 'person/%'
    )
)
update tasks.task
set title = $2, body = $3, created_text_digest = coalesce(created_text_digest, $4)
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `has_goal` query
/// defined in `./src/tasks/comments/sql/has_goal.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HasGoalRow {
  HasGoalRow(has_goal: Bool)
}

/// Runs the `has_goal` query
/// defined in `./src/tasks/comments/sql/has_goal.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn has_goal(
  db: pog.Connection,
  task_id: String,
) -> Result(pog.Returned(HasGoalRow), pog.QueryError) {
  let decoder = {
    use has_goal <- decode.field(0, decode.bool)
    decode.success(HasGoalRow(has_goal:))
  }

  "select exists (
  select 1 from tasks.plan where task_id = $1 and mode = 'goal'
) as has_goal;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `insert_comment` query
/// defined in `./src/tasks/comments/sql/insert_comment.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_comment(
  db: pog.Connection,
  t_ask_id: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with notify_origin as (
  insert into tasks.notice (task_id, claim_no, event, comment_id)
  select t.task_id, t.claim_no, 'question', $2 from tasks.task t
  join tasks.origin o on o.task_id = t.task_id
  where t.task_id = $1 and $4 = 'question'
  on conflict do nothing
)
insert into tasks.comment (
  task_id, comment_id, author, kind, body, turn_id, question_id
) values ($1, $2, $3, $4, $5, nullif($6, ''), nullif($7, ''))
on conflict do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_comments` query
/// defined in `./src/tasks/comments/sql/list_comments.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListCommentsRow {
  ListCommentsRow(
    comment_id: String,
    author: String,
    kind: String,
    body: String,
    version: Int,
    question_id: Option(String),
    turn_id: Option(String),
    created_at: String,
  )
}

/// Runs the `list_comments` query
/// defined in `./src/tasks/comments/sql/list_comments.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_comments(
  db: pog.Connection,
  t_board_id: String,
  t_ask_id: String,
) -> Result(pog.Returned(ListCommentsRow), pog.QueryError) {
  let decoder = {
    use comment_id <- decode.field(0, decode.string)
    use author <- decode.field(1, decode.string)
    use kind <- decode.field(2, decode.string)
    use body <- decode.field(3, decode.string)
    use version <- decode.field(4, decode.int)
    use question_id <- decode.field(5, decode.optional(decode.string))
    use turn_id <- decode.field(6, decode.optional(decode.string))
    use created_at <- decode.field(7, decode.string)
    decode.success(ListCommentsRow(
      comment_id:,
      author:,
      kind:,
      body:,
      version:,
      question_id:,
      turn_id:,
      created_at:,
    ))
  }

  "select c.comment_id, c.author, c.kind, c.body, c.version, c.question_id,
  c.turn_id,
  to_char(c.created_at at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"') as created_at
from tasks.comment c
join tasks.task t on t.task_id = c.task_id
where t.board_id = $1 and t.task_id = $2
order by c.position;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_request` query
/// defined in `./src/tasks/comments/sql/read_request.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadRequestRow {
  ReadRequestRow(digest: String)
}

/// Runs the `read_request` query
/// defined in `./src/tasks/comments/sql/read_request.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_request(
  db: pog.Connection,
  task_id: String,
  arg_2: String,
) -> Result(pog.Returned(ReadRequestRow), pog.QueryError) {
  let decoder = {
    use digest <- decode.field(0, decode.string)
    decode.success(ReadRequestRow(digest:))
  }

  "select digest from tasks.change_request
where task_id = $1 and request_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `record_request` query
/// defined in `./src/tasks/comments/sql/record_request.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn record_request(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.change_request (task_id, request_key, digest)
values ($1, $2, $3);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `set_priority` query
/// defined in `./src/tasks/comments/sql/set_priority.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_priority(
  db: pog.Connection,
  arg_1: String,
  priority: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update tasks.task set priority = $2 where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(priority))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `turn_starter` query
/// defined in `./src/tasks/comments/sql/turn_starter.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TurnStarterRow {
  TurnStarterRow(starter: String)
}

/// The task is locked. The binding must still name this exact turn and claim.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn turn_starter(
  db: pog.Connection,
  t_ask_id: String,
  t_claim_no: Int,
  r_turn_id: String,
) -> Result(pog.Returned(TurnStarterRow), pog.QueryError) {
  let decoder = {
    use starter <- decode.field(0, decode.string)
    decode.success(TurnStarterRow(starter:))
  }

  "-- The task is locked. The binding must still name this exact turn and claim.
select r.starter
from tasks.thread_run r
join tasks.task t on t.task_id = r.task_id and t.claim_no = r.claim_no
where t.task_id = $1 and t.claim_no = $2 and r.turn_id = $3
  and t.status = 'running' and t.lease_until > clock_timestamp()
for update of r;
"
  |> pog.query
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
