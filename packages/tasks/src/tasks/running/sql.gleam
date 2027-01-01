//// This module contains the code to run the sql queries defined in
//// `./src/tasks/running/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `attempt_stopped` query
/// defined in `./src/tasks/running/sql/attempt_stopped.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AttemptStoppedRow {
  AttemptStoppedRow(stopped: Int)
}

/// Runs the `attempt_stopped` query
/// defined in `./src/tasks/running/sql/attempt_stopped.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn attempt_stopped(
  db: pog.Connection,
  task_id: String,
  claim_no: Int,
  arg_3: String,
) -> Result(pog.Returned(AttemptStoppedRow), pog.QueryError) {
  let decoder = {
    use stopped <- decode.field(0, decode.int)
    decode.success(AttemptStoppedRow(stopped:))
  }

  "select 1 as stopped from tasks.stopped_attempt
where task_id = $1 and claim_no = $2 and starter = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(claim_no))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `bound_attempts` query
/// defined in `./src/tasks/running/sql/bound_attempts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type BoundAttemptsRow {
  BoundAttemptsRow(
    board_id: String,
    task_id: String,
    claim_no: Int,
    starter: String,
    worker_id: String,
  )
}

/// One snapshot across the transition from scheduled to claimed. A deferred
/// start can already have a conversation before its first message or claim.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bound_attempts(
  db: pog.Connection,
  arg_1: List(String),
  t_assignee: String,
) -> Result(pog.Returned(BoundAttemptsRow), pog.QueryError) {
  let decoder = {
    use board_id <- decode.field(0, decode.string)
    use task_id <- decode.field(1, decode.string)
    use claim_no <- decode.field(2, decode.int)
    use starter <- decode.field(3, decode.string)
    use worker_id <- decode.field(4, decode.string)
    decode.success(BoundAttemptsRow(
      board_id:,
      task_id:,
      claim_no:,
      starter:,
      worker_id:,
    ))
  }

  "-- One snapshot across the transition from scheduled to claimed. A deferred
-- start can already have a conversation before its first message or claim.
select t.board_id, t.task_id, p.start_claim + 1 as claim_no,
       p.start_by as starter, '' as worker_id
from tasks.plan p join tasks.task t on t.task_id = p.task_id
where t.board_id = any($1::text[]) and t.assignee = $2
  and t.status in ('todo', 'ready') and p.start_at is not null
  and t.claim_no = p.start_claim
union all
select t.board_id, t.task_id, t.claim_no, '', c.worker_id
from tasks.task t join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
where t.board_id = any($1::text[]) and t.assignee = $2 and t.status = 'running';
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(t_assignee))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_running` query
/// defined in `./src/tasks/running/sql/list_running.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListRunningRow {
  ListRunningRow(board_id: String, task_id: String, turn_id: String)
}

/// The running tasks of one assignee on every board, oldest first: all, or with
/// $3 those with a goal. `turn_id` is the turn of its run. It is empty where the
/// task has to be looked at whatever a turn does: none is bound, a review limits
/// the run, or less than half of a lease of $2 seconds is left.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_running(
  db: pog.Connection,
  t_assignee: String,
  arg_2: Int,
  arg_3: Bool,
) -> Result(pog.Returned(ListRunningRow), pog.QueryError) {
  let decoder = {
    use board_id <- decode.field(0, decode.string)
    use task_id <- decode.field(1, decode.string)
    use turn_id <- decode.field(2, decode.string)
    decode.success(ListRunningRow(board_id:, task_id:, turn_id:))
  }

  "-- The running tasks of one assignee on every board, oldest first: all, or with
-- $3 those with a goal. `turn_id` is the turn of its run. It is empty where the
-- task has to be looked at whatever a turn does: none is bound, a review limits
-- the run, or less than half of a lease of $2 seconds is left.
select t.board_id, t.task_id,
  case
    when t.agent_review
      or t.lease_until < clock_timestamp() + $2::int * interval '1 second' / 2
    then ''
    else coalesce(r.turn_id, '')
  end as turn_id
from tasks.task t
left join tasks.thread_run r on r.task_id = t.task_id and r.claim_no = t.claim_no
where t.status = 'running' and t.assignee = $1
  and (not $3::boolean or exists (
    select 1 from tasks.plan p where p.task_id = t.task_id and p.mode = 'goal'
  ))
order by t.created_at, t.task_id;
"
  |> pog.query
  |> pog.parameter(pog.text(t_assignee))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.bool(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Both quarantine and release can encounter the same attempt.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn stop_attempts(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(Int),
  arg_3: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Both quarantine and release can encounter the same attempt.
insert into tasks.stopped_attempt (task_id, claim_no, starter)
select task_id, claim_no, starter
from unnest($1::text[], $2::int[], $3::text[]) as stopped(task_id, claim_no, starter)
order by task_id, claim_no, starter
on conflict do nothing;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
