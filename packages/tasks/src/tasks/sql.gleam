//// This module contains the code to run the sql queries defined in
//// `./src/tasks/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// How the attempt ended. The reason and the note are empty unless it blocked.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_claim(
  db: pog.Connection,
  t_ask_id: String,
  t_claim_no: Int,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- How the attempt ended. The reason and the note are empty unless it blocked.
with queue_stop as (
  update tasks.thread_run r set stop_pending_at = clock_timestamp()
  from tasks.task t join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
  where $3 = 'cancelled' and t.task_id = $1 and t.claim_no = $2
    and r.task_id = t.task_id and r.claim_no = t.claim_no
    and t.status = 'cancelled' and t.assignee = 'agent' and t.board_id = 'person/' || r.starter
    and c.opened and c.worker_id = 'agent/' || r.starter
)
update tasks.claim
set outcome = $3, block_reason = nullif($4, ''), block_note = nullif($5, ''),
  notice_code = coalesce(nullif($6, ''), notice_code)
where task_id = $1 and claim_no = $2 and outcome is null;
"
  |> pog.query
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The set-based form of `domain.follow_parents` for the children of a task that
/// became done: a `todo` child with no unfinished parent becomes `ready`. A child
/// that changes meanwhile is checked again and left alone unless it is `todo`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn free_children(
  db: pog.Connection,
  freed_parent_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The set-based form of `domain.follow_parents` for the children of a task that
-- became done: a `todo` child with no unfinished parent becomes `ready`. A child
-- that changes meanwhile is checked again and left alone unless it is `todo`.
update tasks.task as child
set status = 'ready'
from tasks.link as freed
where freed.parent_id = $1
  and child.task_id = freed.child_id
  and child.status = 'todo'
  and not exists (
    select 1
    from tasks.link as link
    join tasks.task as parent on parent.task_id = link.parent_id
    where link.child_id = child.task_id and parent.status <> 'done'
  );
"
  |> pog.query
  |> pog.parameter(pog.text(freed_parent_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_board` query
/// defined in `./src/tasks/sql/lock_board.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockBoardRow {
  LockBoardRow(locked: Int)
}

/// One change at a time of the links of a board, and of what waits on them.
/// Always taken before any row lock.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_board(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockBoardRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.int)
    decode.success(LockBoardRow(locked:))
  }

  "-- One change at a time of the links of a board, and of what waits on them.
-- Always taken before any row lock.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('tasks.board:' || $1::text, 0));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_task` query
/// defined in `./src/tasks/sql/lock_task.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockTaskRow {
  LockTaskRow(task_id: String)
}

/// The row lock orders every change of one task. Nothing else is read here: this
/// statement may read the clock before it waits for the lock.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_task(
  db: pog.Connection,
  board_id: String,
  task_id: String,
) -> Result(pog.Returned(LockTaskRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    decode.success(LockTaskRow(task_id:))
  }

  "-- The row lock orders every change of one task. Nothing else is read here: this
-- statement may read the clock before it waits for the lock.
select task_id
from tasks.task
where board_id = $1 and task_id = $2
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_claim` query
/// defined in `./src/tasks/sql/read_claim.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadClaimRow {
  ReadClaimRow(
    outcome: Option(String),
    block_reason: Option(String),
    block_note: Option(String),
    owner_answer: Option(String),
    notice_code: Option(String),
  )
}

/// Runs the `read_claim` query
/// defined in `./src/tasks/sql/read_claim.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_claim(
  db: pog.Connection,
  task_id: String,
  arg_2: Int,
) -> Result(pog.Returned(ReadClaimRow), pog.QueryError) {
  let decoder = {
    use outcome <- decode.field(0, decode.optional(decode.string))
    use block_reason <- decode.field(1, decode.optional(decode.string))
    use block_note <- decode.field(2, decode.optional(decode.string))
    use owner_answer <- decode.field(3, decode.optional(decode.string))
    use notice_code <- decode.field(4, decode.optional(decode.string))
    decode.success(ReadClaimRow(
      outcome:,
      block_reason:,
      block_note:,
      owner_answer:,
      notice_code:,
    ))
  }

  "select outcome, block_reason, block_note, owner_answer,
  notice_code
from tasks.claim
where task_id = $1 and claim_no = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_task` query
/// defined in `./src/tasks/sql/read_task.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadTaskRow {
  ReadTaskRow(
    title: String,
    body: String,
    created_text_digest: Option(String),
    card_model: Option(String),
    created_model: Option(String),
    chat_model: Option(String),
    board_model: Option(String),
    model: Option(String),
    model_source: Option(String),
    comment_count: Int,
    review_required: Bool,
    review_stop: Option(String),
    created_parents: List(String),
    assignee: Option(String),
    assignment_no: Int,
    created_assignee: Option(String),
    created_review_required: Bool,
    status: String,
    claim_no: Int,
    lease_expired: Bool,
    seconds_left: Int,
    block_reason: Option(String),
    block_note: Option(String),
    block_code: Option(String),
    parents: List(String),
    unfinished_parents: Bool,
    agent_review: Bool,
    priority: Int,
    created_priority: Int,
  )
}

/// After a lock this is its own statement, so that the state and the clock are
/// read when the wait is over.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_task(
  db: pog.Connection,
  task_board_id: String,
  arg_2: String,
) -> Result(pog.Returned(ReadTaskRow), pog.QueryError) {
  let decoder = {
    use title <- decode.field(0, decode.string)
    use body <- decode.field(1, decode.string)
    use created_text_digest <- decode.field(2, decode.optional(decode.string))
    use card_model <- decode.field(3, decode.optional(decode.string))
    use created_model <- decode.field(4, decode.optional(decode.string))
    use chat_model <- decode.field(5, decode.optional(decode.string))
    use board_model <- decode.field(6, decode.optional(decode.string))
    use model <- decode.field(7, decode.optional(decode.string))
    use model_source <- decode.field(8, decode.optional(decode.string))
    use comment_count <- decode.field(9, decode.int)
    use review_required <- decode.field(10, decode.bool)
    use review_stop <- decode.field(11, decode.optional(decode.string))
    use created_parents <- decode.field(12, decode.list(decode.string))
    use assignee <- decode.field(13, decode.optional(decode.string))
    use assignment_no <- decode.field(14, decode.int)
    use created_assignee <- decode.field(15, decode.optional(decode.string))
    use created_review_required <- decode.field(16, decode.bool)
    use status <- decode.field(17, decode.string)
    use claim_no <- decode.field(18, decode.int)
    use lease_expired <- decode.field(19, decode.bool)
    use seconds_left <- decode.field(20, decode.int)
    use block_reason <- decode.field(21, decode.optional(decode.string))
    use block_note <- decode.field(22, decode.optional(decode.string))
    use block_code <- decode.field(23, decode.optional(decode.string))
    use parents <- decode.field(24, decode.list(decode.string))
    use unfinished_parents <- decode.field(25, decode.bool)
    use agent_review <- decode.field(26, decode.bool)
    use priority <- decode.field(27, decode.int)
    use created_priority <- decode.field(28, decode.int)
    decode.success(ReadTaskRow(
      title:,
      body:,
      created_text_digest:,
      card_model:,
      created_model:,
      chat_model:,
      board_model:,
      model:,
      model_source:,
      comment_count:,
      review_required:,
      review_stop:,
      created_parents:,
      assignee:,
      assignment_no:,
      created_assignee:,
      created_review_required:,
      status:,
      claim_no:,
      lease_expired:,
      seconds_left:,
      block_reason:,
      block_note:,
      block_code:,
      parents:,
      unfinished_parents:,
      agent_review:,
      priority:,
      created_priority:,
    ))
  }

  "-- After a lock this is its own statement, so that the state and the clock are
-- read when the wait is over.
select
  task.title,
  task.body,
  task.created_text_digest,
  task.card_model,
  task.created_model,
  task.chat_model,
  setting.model as board_model,
  claim.model,
  claim.model_source,
  (select count(*) from tasks.comment c where c.task_id = task.task_id) as comment_count,
  task.review_required,
  task.review_stop,
  task.created_parents,
  task.assignee,
  task.assignment_no,
  task.created_assignee,
  coalesce(
    task.created_review_required, task.review_required
  ) as created_review_required,
  task.status,
  task.claim_no,
  coalesce(task.lease_until <= clock_timestamp(), false) as lease_expired,
  -- A second read of the clock: the lease may have ended since the first one.
  greatest(
    floor(extract(epoch from task.lease_until - clock_timestamp())), 0
  )::int as seconds_left,
  task.block_reason,
  task.block_note,
  task.block_code,
  array(
    select link.parent_id
    from tasks.link as link
    where link.child_id = task.task_id
    order by link.parent_id
  ) as parents,
  exists (
    select 1
    from tasks.link as link
    join tasks.task as parent on parent.task_id = link.parent_id
    where link.child_id = task.task_id and parent.status <> 'done'
  ) as unfinished_parents,
  task.agent_review,
  task.priority,
  task.created_priority
from tasks.task as task
left join tasks.board_model setting on setting.board_id = task.board_id
left join tasks.claim claim on claim.task_id = task.task_id and claim.claim_no = task.claim_no
where task.board_id = $1 and task.task_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(task_board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Every move but a claim and a block: no lease and no reason is left.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_status(
  db: pog.Connection,
  t_ask_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Every move but a claim and a block: no lease and no reason is left.
with notify_origin as (
  insert into tasks.notice (task_id, claim_no, event)
  select t.task_id, t.claim_no, $2 from tasks.task t
  join tasks.origin o on o.task_id = t.task_id
  where t.task_id = $1 and $2 in ('done', 'review', 'cancelled')
    -- A project speaks for its parts: only their questions and failures do.
    and not exists (select 1 from tasks.plan_card p
      where p.task_id = t.task_id and p.project_id <> t.task_id)
)
update tasks.task
set status = $2, lease_until = null, block_reason = null, block_note = null,
  block_code = null,
  board_position = case
    when status in ('todo', 'ready') and $2 in ('todo', 'ready') then board_position
  end,
    completed_at = case
      when $2 = 'done' and status <> 'done' then clock_timestamp()
      else completed_at
    end
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
