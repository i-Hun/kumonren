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
  task_id: String,
  claim_no: Int,
  arg_3: String,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- How the attempt ended. The reason and the note are empty unless it blocked.
update tasks.claim
set outcome = $3, block_reason = nullif($4, ''), block_note = nullif($5, '')
where task_id = $1 and claim_no = $2 and outcome is null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(claim_no))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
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
    decode.success(ReadClaimRow(
      outcome:,
      block_reason:,
      block_note:,
      owner_answer:,
    ))
  }

  "select outcome, block_reason, block_note, owner_answer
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
    review_required: Bool,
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
    parents: List(String),
    unfinished_parents: Bool,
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
    use review_required <- decode.field(2, decode.bool)
    use created_parents <- decode.field(3, decode.list(decode.string))
    use assignee <- decode.field(4, decode.optional(decode.string))
    use assignment_no <- decode.field(5, decode.int)
    use created_assignee <- decode.field(6, decode.optional(decode.string))
    use created_review_required <- decode.field(7, decode.bool)
    use status <- decode.field(8, decode.string)
    use claim_no <- decode.field(9, decode.int)
    use lease_expired <- decode.field(10, decode.bool)
    use seconds_left <- decode.field(11, decode.int)
    use block_reason <- decode.field(12, decode.optional(decode.string))
    use block_note <- decode.field(13, decode.optional(decode.string))
    use parents <- decode.field(14, decode.list(decode.string))
    use unfinished_parents <- decode.field(15, decode.bool)
    decode.success(ReadTaskRow(
      title:,
      body:,
      review_required:,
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
      parents:,
      unfinished_parents:,
    ))
  }

  "-- After a lock this is its own statement, so that the state and the clock are
-- read when the wait is over.
select
  task.title,
  task.body,
  task.review_required,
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
  ) as unfinished_parents
from tasks.task as task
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
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Every move but a claim and a block: no lease and no reason is left.
update tasks.task
set status = $2, lease_until = null, block_reason = null, block_note = null
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
