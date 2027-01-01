//// This module contains the code to run the sql queries defined in
//// `./src/tasks/personal/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Consumed under the destination session lock in the message transaction.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn deliver_notice(
  db: pog.Connection,
  n_id: Int,
  o_session_id: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Consumed under the destination session lock in the message transaction.
delete from tasks.notice n using tasks.origin o
where n.id = $1 and o.task_id = n.task_id and o.session_id = $2 and o.turn_id = $3;
"
  |> pog.query
  |> pog.parameter(pog.int(n_id))
  |> pog.parameter(pog.text(o_session_id))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `dispatchable` query
/// defined in `./src/tasks/personal/sql/dispatchable.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DispatchableRow {
  DispatchableRow(
    board_id: String,
    task_id: String,
    claim_no: Int,
    status: String,
    returned: Bool,
  )
}

/// A restart after the claim reuses its deterministic opening. A turn
/// that was already bound never gets a second opening, even after erasure.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn dispatchable(
  db: pog.Connection,
) -> Result(pog.Returned(DispatchableRow), pog.QueryError) {
  let decoder = {
    use board_id <- decode.field(0, decode.string)
    use task_id <- decode.field(1, decode.string)
    use claim_no <- decode.field(2, decode.int)
    use status <- decode.field(3, decode.string)
    use returned <- decode.field(4, decode.bool)
    decode.success(DispatchableRow(
      board_id:,
      task_id:,
      claim_no:,
      status:,
      returned:,
    ))
  }

  "-- A restart after the claim reuses its deterministic opening. A turn
-- that was already bound never gets a second opening, even after erasure.
select t.board_id, t.task_id, t.claim_no, t.status,
  -- The owner once put the card back to work: the retries after it are theirs too.
  exists (select 1 from tasks.claim a where a.task_id = t.task_id
    and a.owner_answer in ('unblocked', 'sent_back')) as returned
from tasks.task t left join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
left join tasks.board_model b on b.board_id = t.board_id
where t.board_id like 'person/%' and t.assignee = 'agent'
  -- The review step starts a returned card, and a stopped one stays stopped.
  and not (t.agent_review and (t.review_stop is not null
    or coalesce(c.owner_answer, '') = 'sent_back'))
  and not exists (select 1 from tasks.plan_card p where p.task_id = t.task_id and p.held)
  and (
  -- An erased card has no work left.
  (t.status = 'ready' and not (t.title = '[erased]' and t.body = '')
    and coalesce(t.card_model, b.model, t.chat_model) is not null)
  or (t.status = 'running' and not c.opened and c.worker_id = 'agent/' || substr(t.board_id, 8))
)
-- A card waits until its time.
and not exists (
  select 1 from tasks.plan p
  where p.task_id = t.task_id
    and p.start_at > extract(epoch from clock_timestamp())
)
order by t.priority desc, t.board_position, t.created_at, t.task_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `failed` query
/// defined in `./src/tasks/personal/sql/failed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FailedRow {
  FailedRow(previous: Int)
}

/// A user return or unblock begins a fresh retry allowance. Lease
/// successors of an attempt do not consume the allowance.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn failed(
  db: pog.Connection,
  c_task_id: String,
  c_laim_no: Int,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(FailedRow), pog.QueryError) {
  let decoder = {
    use previous <- decode.field(0, decode.int)
    decode.success(FailedRow(previous:))
  }

  "-- A user return or unblock begins a fresh retry allowance. Lease
-- successors of an attempt do not consume the allowance.
update tasks.claim c set run_failure = $3, notice_code = nullif($4, '')
where c.task_id = $1 and c.claim_no = $2 and c.outcome is null
returning (select count(*) from tasks.claim earlier
  where earlier.task_id = c.task_id and earlier.run_failure is not null
  and earlier.claim_no < c.claim_no and earlier.claim_no > coalesce((
    select max(a.claim_no) from tasks.claim a where a.task_id = c.task_id
    and a.owner_answer is not null), 0)) as previous;
"
  |> pog.query
  |> pog.parameter(pog.text(c_task_id))
  |> pog.parameter(pog.int(c_laim_no))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The card is locked by binding. A stale opening, also one with the text of a
/// card that was erased since, must roll back its inbox write.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_opened(
  db: pog.Connection,
  t_ask_id: String,
  t_claim_no: Int,
  arg_3: String,
  r_session_id: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The card is locked by binding. A stale opening, also one with the text of a
-- card that was erased since, must roll back its inbox write.
update tasks.claim c set opened = true from tasks.task t
where t.task_id = $1 and t.claim_no = $2 and t.status = 'running'
  and t.assignee = 'agent' and t.board_id = 'person/' || $3
  and c.task_id = t.task_id and c.claim_no = t.claim_no and not c.opened
  and not (t.title = '[erased]' and t.body = '')
  and c.worker_id = 'agent/' || $3
  and exists (select 1 from tasks.thread_run r where r.task_id = c.task_id
              and r.claim_no = c.claim_no and r.session_id = $4 and r.turn_id = $5);
"
  |> pog.query
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(r_session_id))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `opening` query
/// defined in `./src/tasks/personal/sql/opening.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpeningRow {
  OpeningRow(opened: Bool, session_id: String, turn_id: String)
}

/// Runs the `opening` query
/// defined in `./src/tasks/personal/sql/opening.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn opening(
  db: pog.Connection,
  t_board_id: String,
  t_ask_id: String,
  arg_3: Int,
) -> Result(pog.Returned(OpeningRow), pog.QueryError) {
  let decoder = {
    use opened <- decode.field(0, decode.bool)
    use session_id <- decode.field(1, decode.string)
    use turn_id <- decode.field(2, decode.string)
    decode.success(OpeningRow(opened:, session_id:, turn_id:))
  }

  "select c.opened, coalesce(r.session_id, '') as session_id, coalesce(r.turn_id, '') as turn_id
from tasks.claim c join tasks.task t on t.task_id = c.task_id
left join tasks.thread_run r on r.task_id = c.task_id and r.claim_no = c.claim_no
where t.board_id = $1 and t.task_id = $2 and c.claim_no = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pending` query
/// defined in `./src/tasks/personal/sql/pending.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PendingRow {
  PendingRow(
    id: Int,
    board_id: String,
    task_id: String,
    claim_no: Int,
    event: String,
    session_id: String,
    turn_id: String,
    title: String,
    detail: String,
  )
}

/// Runs the `pending` query
/// defined in `./src/tasks/personal/sql/pending.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pending(
  db: pog.Connection,
) -> Result(pog.Returned(PendingRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    use board_id <- decode.field(1, decode.string)
    use task_id <- decode.field(2, decode.string)
    use claim_no <- decode.field(3, decode.int)
    use event <- decode.field(4, decode.string)
    use session_id <- decode.field(5, decode.string)
    use turn_id <- decode.field(6, decode.string)
    use title <- decode.field(7, decode.string)
    use detail <- decode.field(8, decode.string)
    decode.success(PendingRow(
      id:,
      board_id:,
      task_id:,
      claim_no:,
      event:,
      session_id:,
      turn_id:,
      title:,
      detail:,
    ))
  }

  "select n.id, t.board_id, n.task_id, n.claim_no, n.event, o.session_id, o.turn_id,
  left(t.title, 512) as title,
  left(coalesce(q.body, c.block_note, c.result, ''), 3500) as detail
from tasks.notice n join tasks.origin o on o.task_id = n.task_id
join tasks.task t on t.task_id = n.task_id
left join tasks.claim c on c.task_id = n.task_id and c.claim_no = n.claim_no
left join tasks.comment q on q.task_id = n.task_id and q.comment_id = n.comment_id
order by n.id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pending_stops` query
/// defined in `./src/tasks/personal/sql/pending_stops.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PendingStopsRow {
  PendingStopsRow(
    task_id: String,
    claim_no: Int,
    session_id: String,
    turn_id: String,
  )
}

/// Rotate the batch before contacting sessions so a failing stop cannot starve others.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pending_stops(
  db: pog.Connection,
) -> Result(pog.Returned(PendingStopsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use claim_no <- decode.field(1, decode.int)
    use session_id <- decode.field(2, decode.string)
    use turn_id <- decode.field(3, decode.string)
    decode.success(PendingStopsRow(task_id:, claim_no:, session_id:, turn_id:))
  }

  "-- Rotate the batch before contacting sessions so a failing stop cannot starve others.
with batch as (
  select task_id, claim_no from tasks.thread_run
  where stop_pending_at is not null
  order by stop_pending_at, task_id limit 50 for update skip locked
)
update tasks.thread_run r set stop_pending_at = clock_timestamp()
from batch b where r.task_id = b.task_id and r.claim_no = b.claim_no
returning r.task_id, r.claim_no, r.session_id, r.turn_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `renew` query
/// defined in `./src/tasks/personal/sql/renew.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RenewRow {
  RenewRow(task_id: String)
}

/// Only the very same still-running, bound attempt may bridge a hub outage. The
/// lease is written again only when less than half of it is left.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn renew(
  db: pog.Connection,
  t_ask_id: String,
  t_claim_no: Int,
  r_turn_id: String,
  arg_4: Int,
) -> Result(pog.Returned(RenewRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    decode.success(RenewRow(task_id:))
  }

  "-- Only the very same still-running, bound attempt may bridge a hub outage. The
-- lease is written again only when less than half of it is left.
with run as (
  select t.task_id, t.lease_until
  from tasks.task t join tasks.thread_run r
    on r.task_id = t.task_id and r.claim_no = t.claim_no
  where t.task_id = $1 and t.status = 'running'
    and t.claim_no = $2 and t.assignee = 'agent' and t.board_id = 'person/' || r.starter
    and r.turn_id = $3
), renewed as (
  update tasks.task t set lease_until = clock_timestamp() + $4::int * interval '1 second'
  from run where t.task_id = run.task_id and t.status = 'running' and t.claim_no = $2
    and run.lease_until < clock_timestamp() + $4::int * interval '1 second' / 2
)
select task_id from run;
"
  |> pog.query
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.parameter(pog.int(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `save_origin` query
/// defined in `./src/tasks/personal/sql/save_origin.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_origin(
  db: pog.Connection,
  board_id: String,
  task_id: String,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.origin (task_id, session_id, turn_id)
select task_id, $3, $4 from tasks.task
where board_id = $1 and board_id like 'person/%' and task_id = $2
on conflict (task_id) do update set session_id = excluded.session_id
where tasks.origin.session_id = excluded.session_id and tasks.origin.turn_id = excluded.turn_id;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A concurrent hub may have acknowledged the same stop or erased the binding.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn stopped(
  db: pog.Connection,
  task_id: String,
  claim_no: Int,
  session_id: String,
  turn_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A concurrent hub may have acknowledged the same stop or erased the binding.
update tasks.thread_run set stop_pending_at = null
where task_id = $1 and claim_no = $2 and session_id = $3 and turn_id = $4
  and stop_pending_at is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(claim_no))
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
