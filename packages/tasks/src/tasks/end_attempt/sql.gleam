//// This module contains the code to run the sql queries defined in
//// `./src/tasks/end_attempt/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Runs the `block_task` query
/// defined in `./src/tasks/end_attempt/sql/block_task.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn block_task(
  db: pog.Connection,
  t_ask_id: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with notify_origin as (
  insert into tasks.notice (task_id, claim_no, event)
  select t.task_id, t.claim_no, 'blocked' from tasks.task t
  join tasks.origin o on o.task_id = t.task_id
  where t.task_id = $1
)
update tasks.task
set status = 'blocked', board_position = null,
  lease_until = null, block_reason = $2, block_note = $3,
  block_code = nullif($4, '')
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `post_result` query
/// defined in `./src/tasks/end_attempt/sql/post_result.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PostResultRow {
  PostResultRow(posted: Bool, repeated: Bool)
}

/// A previous hub may have committed the reply before finishing. Only an
/// identical post for this turn can be kept in place of the new one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn post_result(
  db: pog.Connection,
  task_id: String,
  comment_id: String,
  body: String,
  turn_id: String,
) -> Result(pog.Returned(PostResultRow), pog.QueryError) {
  let decoder = {
    use posted <- decode.field(0, decode.bool)
    use repeated <- decode.field(1, decode.bool)
    decode.success(PostResultRow(posted:, repeated:))
  }

  "-- A previous hub may have committed the reply before finishing. Only an
-- identical post for this turn can be kept in place of the new one.
with added as (
  insert into tasks.comment (task_id, comment_id, author, kind, body, turn_id)
  values ($1, $2, 'agent', 'agent', $3, $4)
  on conflict do nothing
  returning comment_id
)
select exists (select 1 from added) as posted, exists (
  select 1 from tasks.comment
  where task_id = $1 and comment_id = $2 and author = 'agent' and kind = 'agent'
    and body = $3 and turn_id = $4
) as repeated;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(comment_id))
  |> pog.parameter(pog.text(body))
  |> pog.parameter(pog.text(turn_id))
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

/// A row you get from running the `submission_claims` query
/// defined in `./src/tasks/end_attempt/sql/submission_claims.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SubmissionClaimsRow {
  SubmissionClaimsRow(
    claim_no: Int,
    worker_id: String,
    claim_key: String,
    outcome: Option(String),
    session_id: Option(String),
    turn_id: Option(String),
    starter: Option(String),
  )
}

/// The locked card has at most one binding across a recovery chain.
/// A cycle may have moved it; a settlement retry leaves it in place.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn submission_claims(
  db: pog.Connection,
  c_task_id: String,
  arg_2: Int,
  arg_3: Int,
) -> Result(pog.Returned(SubmissionClaimsRow), pog.QueryError) {
  let decoder = {
    use claim_no <- decode.field(0, decode.int)
    use worker_id <- decode.field(1, decode.string)
    use claim_key <- decode.field(2, decode.string)
    use outcome <- decode.field(3, decode.optional(decode.string))
    use session_id <- decode.field(4, decode.optional(decode.string))
    use turn_id <- decode.field(5, decode.optional(decode.string))
    use starter <- decode.field(6, decode.optional(decode.string))
    decode.success(SubmissionClaimsRow(
      claim_no:,
      worker_id:,
      claim_key:,
      outcome:,
      session_id:,
      turn_id:,
      starter:,
    ))
  }

  "-- The locked card has at most one binding across a recovery chain.
-- A cycle may have moved it; a settlement retry leaves it in place.
select c.claim_no, c.worker_id, c.claim_key, c.outcome,
  r.session_id, r.turn_id, r.starter
from tasks.claim c
left join tasks.thread_run r on r.task_id = c.task_id and r.claim_no = c.claim_no
where c.task_id = $1 and c.claim_no between $2 and $3
order by c.claim_no;
"
  |> pog.query
  |> pog.parameter(pog.text(c_task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
