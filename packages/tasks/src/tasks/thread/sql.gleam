//// This module contains the code to run the sql queries defined in
//// `./src/tasks/thread/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `active_runs` query
/// defined in `./src/tasks/thread/sql/active_runs.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ActiveRunsRow {
  ActiveRunsRow(
    board_id: String,
    task_id: String,
    claim_no: Int,
    session_id: String,
    turn_id: String,
    starter: String,
  )
}

/// Runs the `active_runs` query
/// defined in `./src/tasks/thread/sql/active_runs.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn active_runs(
  db: pog.Connection,
  r_turn_id: String,
) -> Result(pog.Returned(ActiveRunsRow), pog.QueryError) {
  let decoder = {
    use board_id <- decode.field(0, decode.string)
    use task_id <- decode.field(1, decode.string)
    use claim_no <- decode.field(2, decode.int)
    use session_id <- decode.field(3, decode.string)
    use turn_id <- decode.field(4, decode.string)
    use starter <- decode.field(5, decode.string)
    decode.success(ActiveRunsRow(
      board_id:,
      task_id:,
      claim_no:,
      session_id:,
      turn_id:,
      starter:,
    ))
  }

  "select t.board_id, r.task_id, r.claim_no, r.session_id, r.turn_id, r.starter
from tasks.thread_run r join tasks.task t on t.task_id = r.task_id and t.claim_no = r.claim_no
where t.status = 'running' and t.lease_until > clock_timestamp() and r.turn_id = $1
order by r.task_id;
"
  |> pog.query
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `address` query
/// defined in `./src/tasks/thread/sql/address.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn address(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
  arg_4: Int,
  arg_5: String,
  arg_6: String,
  arg_7: String,
  arg_8: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.thread_delivery
  (task_id, claim_no, comment_id, version, author, session_id, turn_id, sequence)
values ($1, $2, $3, $4, $5, $6, $7, $8);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.int(arg_8))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Caller holds the card lock. A goal's later cycle replaces the earlier one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bind_run(
  db: pog.Connection,
  t_board_id: String,
  t_ask_id: String,
  t_claim_no: Int,
  arg_4: String,
  arg_5: String,
  arg_6: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Caller holds the card lock. A goal's later cycle replaces the earlier one.
insert into tasks.thread_run (task_id, claim_no, session_id, turn_id, starter)
select t.task_id, t.claim_no, $4, $5, $6 from tasks.task t
where t.board_id = $1 and t.task_id = $2 and t.claim_no = $3 and t.status = 'running'
on conflict (task_id, claim_no) do update set turn_id = excluded.turn_id
where tasks.thread_run.session_id = excluded.session_id
  and tasks.thread_run.starter = excluded.starter;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `comment_addresses` query
/// defined in `./src/tasks/thread/sql/comment_addresses.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CommentAddressesRow {
  CommentAddressesRow(session_id: String, sequence: Int)
}

/// Where one person's comments on a card were sent. Only a comment that a person
/// wrote gets an address, and it stays after an edit or removal.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn comment_addresses(
  db: pog.Connection,
  task_id: String,
  arg_2: String,
) -> Result(pog.Returned(CommentAddressesRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    decode.success(CommentAddressesRow(session_id:, sequence:))
  }

  "-- Where one person's comments on a card were sent. Only a comment that a person
-- wrote gets an address, and it stays after an edit or removal.
select session_id, sequence from tasks.thread_delivery
where task_id = $1 and author = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `current_run` query
/// defined in `./src/tasks/thread/sql/current_run.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CurrentRunRow {
  CurrentRunRow(
    claim_no: Int,
    session_id: String,
    turn_id: String,
    starter: String,
  )
}

/// Runs the `current_run` query
/// defined in `./src/tasks/thread/sql/current_run.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn current_run(
  db: pog.Connection,
  t_board_id: String,
  arg_2: String,
) -> Result(pog.Returned(CurrentRunRow), pog.QueryError) {
  let decoder = {
    use claim_no <- decode.field(0, decode.int)
    use session_id <- decode.field(1, decode.string)
    use turn_id <- decode.field(2, decode.string)
    use starter <- decode.field(3, decode.string)
    decode.success(CurrentRunRow(claim_no:, session_id:, turn_id:, starter:))
  }

  "select r.claim_no, r.session_id, r.turn_id, r.starter
from tasks.thread_run r join tasks.task t on t.task_id = r.task_id and t.claim_no = r.claim_no
where t.status = 'running' and t.lease_until > clock_timestamp()
  and t.board_id = $1 and t.task_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `declare_block` query
/// defined in `./src/tasks/thread/sql/declare_block.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DeclareBlockRow {
  DeclareBlockRow(task_id: String)
}

/// Runs the `declare_block` query
/// defined in `./src/tasks/thread/sql/declare_block.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn declare_block(
  db: pog.Connection,
  t_board_id: String,
  t_ask_id: String,
  t_claim_no: Int,
  r_turn_id: String,
  declared_reason: String,
) -> Result(pog.Returned(DeclareBlockRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    decode.success(DeclareBlockRow(task_id:))
  }

  "with locked as (
  select t.task_id, t.declared_turn, t.lease_until
  from tasks.task t
  where t.board_id = $1 and t.task_id = $2 and t.claim_no = $3
    and t.status = 'running' and t.lease_until > clock_timestamp()
    and exists (
      select 1
      from tasks.thread_run r
      where r.task_id = t.task_id and r.claim_no = t.claim_no and r.turn_id = $4
    )
  for update of t
), live as (
  -- The lease may have expired while waiting for the lock.
  select task_id, declared_turn
  from locked
  where lease_until > clock_timestamp()
), saved as (
  update tasks.task t
  set declared_turn = $4, declared_reason = $5
  from live
  where t.task_id = live.task_id and live.declared_turn is distinct from $4
  returning t.task_id
)
select task_id from saved
union all
select task_id from live where declared_turn = $4;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.parameter(pog.text(declared_reason))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `declared_block` query
/// defined in `./src/tasks/thread/sql/declared_block.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DeclaredBlockRow {
  DeclaredBlockRow(reason: String)
}

/// Runs the `declared_block` query
/// defined in `./src/tasks/thread/sql/declared_block.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn declared_block(
  db: pog.Connection,
  board_id: String,
  task_id: String,
  arg_3: String,
) -> Result(pog.Returned(DeclaredBlockRow), pog.QueryError) {
  let decoder = {
    use reason <- decode.field(0, decode.string)
    decode.success(DeclaredBlockRow(reason:))
  }

  "select coalesce(declared_reason, '') as reason
from tasks.task
where board_id = $1 and task_id = $2 and declared_turn = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A Done continuation keeps the exact price route saved on the prior claim.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_resume_model(
  db: pog.Connection,
  next_task_id: String,
  prior_claim_no: Int,
  next_claim_no: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A Done continuation keeps the exact price route saved on the prior claim.
update tasks.claim next set model = prior.model, model_source = prior.model_source
from tasks.claim prior
where next.task_id = $1 and next.claim_no = $3 and next.outcome is null
  and prior.task_id = next.task_id and prior.claim_no = $2
  and prior.outcome = 'finished' and prior.model is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(next_task_id))
  |> pog.parameter(pog.int(prior_claim_no))
  |> pog.parameter(pog.int(next_claim_no))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `live_block` query
/// defined in `./src/tasks/thread/sql/live_block.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LiveBlockRow {
  LiveBlockRow(blocked: Bool)
}

/// Runs the `live_block` query
/// defined in `./src/tasks/thread/sql/live_block.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn live_block(
  db: pog.Connection,
  t_board_id: String,
  r_session_id: String,
  r_turn_id: String,
  r_starter: String,
) -> Result(pog.Returned(LiveBlockRow), pog.QueryError) {
  let decoder = {
    use blocked <- decode.field(0, decode.bool)
    decode.success(LiveBlockRow(blocked:))
  }

  "select coalesce(t.declared_turn = r.turn_id, false) as blocked
from tasks.thread_run r join tasks.task t on t.task_id = r.task_id and t.claim_no = r.claim_no
where t.board_id = $1 and r.session_id = $2 and r.turn_id = $3 and r.starter = $4
  and t.assignee = 'agent' and t.status = 'running'
  and (t.declared_turn = r.turn_id or t.lease_until > clock_timestamp());
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(r_session_id))
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.parameter(pog.text(r_starter))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Recovery keeps every receipt. Stop cancels unread comments: on explicit
/// continuation keep only read ones and leave the old addresses for erasure.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn move_run(
  db: pog.Connection,
  task_id: String,
  claim_no: Int,
  claim_no_1: Int,
  turn_id: String,
  arg_5: Bool,
  arg_6: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Recovery keeps every receipt. Stop cancels unread comments: on explicit
-- continuation keep only read ones and leave the old addresses for erasure.
with receipts as (
  update tasks.thread_delivery set claim_no = $3
  where task_id = $1 and claim_no = $2 and $2 <> $3
    and ($5::boolean or comment_id = any($6::text[]))
)
update tasks.thread_run r set claim_no = $3, turn_id = $4
from tasks.task t
where r.task_id = $1 and r.claim_no = $2 and t.task_id = r.task_id
  and t.claim_no = $3 and t.status = 'running' and t.lease_until > clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(claim_no))
  |> pog.parameter(pog.int(claim_no_1))
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.bool(arg_5))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `previous` query
/// defined in `./src/tasks/thread/sql/previous.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PreviousRow {
  PreviousRow(sequence: Int)
}

/// Runs the `previous` query
/// defined in `./src/tasks/thread/sql/previous.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn previous(
  db: pog.Connection,
  d_task_id: String,
  d_claim_no: Int,
  d_comment_id: String,
) -> Result(pog.Returned(PreviousRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    decode.success(PreviousRow(sequence:))
  }

  "select d.sequence from tasks.thread_delivery d
where d.task_id = $1 and d.claim_no = $2 and d.comment_id = $3
order by d.version desc limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(d_task_id))
  |> pog.parameter(pog.int(d_claim_no))
  |> pog.parameter(pog.text(d_comment_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `receipts` query
/// defined in `./src/tasks/thread/sql/receipts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReceiptsRow {
  ReceiptsRow(
    comment_id: String,
    version: Int,
    session_id: String,
    sequence: Int,
  )
}

/// A prior attempt's receipt cannot mark a new delivery as read.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn receipts(
  db: pog.Connection,
  d_task_id: String,
) -> Result(pog.Returned(ReceiptsRow), pog.QueryError) {
  let decoder = {
    use comment_id <- decode.field(0, decode.string)
    use version <- decode.field(1, decode.int)
    use session_id <- decode.field(2, decode.string)
    use sequence <- decode.field(3, decode.int)
    decode.success(ReceiptsRow(comment_id:, version:, session_id:, sequence:))
  }

  "-- A prior attempt's receipt cannot mark a new delivery as read.
select distinct on (d.comment_id) d.comment_id, d.version, d.session_id, d.sequence
from tasks.thread_delivery d join tasks.comment c
  on c.task_id = d.task_id and c.comment_id = d.comment_id and c.version = d.version
where d.task_id = $1
order by d.comment_id, d.claim_no desc;
"
  |> pog.query
  |> pog.parameter(pog.text(d_task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Only the same automated run that completed, or that was stopped, may reopen
/// this card, and only while its owner has not answered it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn reopen(
  db: pog.Connection,
  t_board_id: String,
  t_ask_id: String,
  r_session_id: String,
  r_turn_id: String,
  r_starter: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Only the same automated run that completed, or that was stopped, may reopen
-- this card, and only while its owner has not answered it.
update tasks.task t set status = 'ready', completed_at = null,
  block_reason = null, block_note = null, block_code = null
from tasks.thread_run r
join tasks.claim c on c.task_id = r.task_id and c.claim_no >= r.claim_no
where t.board_id = $1 and t.task_id = $2
  and c.task_id = t.task_id and c.claim_no = t.claim_no
  and r.session_id = $3 and r.turn_id = $4 and r.starter = $5
  and c.owner_answer is null and (
    (t.status in ('done', 'review') and c.outcome = 'finished' and c.model is not null)
    or (t.status = 'blocked' and t.block_code = 'run_stopped' and c.outcome = 'blocked')
  );
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.text(r_session_id))
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.parameter(pog.text(r_starter))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `task_runs` query
/// defined in `./src/tasks/thread/sql/task_runs.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TaskRunsRow {
  TaskRunsRow(task_id: String, session_id: String)
}

/// The conversations that worked on a task of this board, or the tasks of
/// this board that a conversation worked on. An empty value matches nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn task_runs(
  db: pog.Connection,
  t_board_id: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(TaskRunsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    decode.success(TaskRunsRow(task_id:, session_id:))
  }

  "-- The conversations that worked on a task of this board, or the tasks of
-- this board that a conversation worked on. An empty value matches nothing.
select r.task_id, r.session_id
from tasks.thread_run r join tasks.task t on t.task_id = r.task_id
where t.board_id = $1 and (r.task_id = $2 or r.session_id = $3)
order by r.claim_no;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `unsent` query
/// defined in `./src/tasks/thread/sql/unsent.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UnsentRow {
  UnsentRow(comment_id: String, version: Int, author: String, body: String)
}

/// Agent posts never loop back. An answer already reaches its held call.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn unsent(
  db: pog.Connection,
  c_task_id: String,
  d_claim_no: Int,
) -> Result(pog.Returned(UnsentRow), pog.QueryError) {
  let decoder = {
    use comment_id <- decode.field(0, decode.string)
    use version <- decode.field(1, decode.int)
    use author <- decode.field(2, decode.string)
    use body <- decode.field(3, decode.string)
    decode.success(UnsentRow(comment_id:, version:, author:, body:))
  }

  "-- Agent posts never loop back. An answer already reaches its held call.
select c.comment_id, c.version, c.author, c.body
from tasks.comment c
where c.task_id = $1 and c.kind = 'person'
  and not exists (
    select 1 from tasks.thread_delivery d
    where d.task_id = c.task_id and d.claim_no = $2
      and d.comment_id = c.comment_id and d.version = c.version
  )
order by c.position;
"
  |> pog.query
  |> pog.parameter(pog.text(c_task_id))
  |> pog.parameter(pog.int(d_claim_no))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
