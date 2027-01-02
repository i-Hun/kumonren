//// This module contains the code to run the sql queries defined in
//// `./src/sessions/claim_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `automated_at_work` query
/// defined in `./src/sessions/claim_turn/sql/automated_at_work.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AutomatedAtWorkRow {
  AutomatedAtWorkRow(working: Int)
}

/// A fresh statement after the lock of the person, so it sees every rival.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn automated_at_work(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(AutomatedAtWorkRow), pog.QueryError) {
  let decoder = {
    use working <- decode.field(0, decode.int)
    decode.success(AutomatedAtWorkRow(working:))
  }

  "-- A fresh statement after the lock of the person, so it sees every rival.
select coalesce(sum(turns), 0)::bigint as working
from sessions.automated_at_work
where person = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_claimed_turn` query
/// defined in `./src/sessions/claim_turn/sql/find_claimed_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindClaimedTurnRow {
  FindClaimedTurnRow(turn_id: String, sandbox_name: Option(String))
}

/// A superseded key is still a request, never a fresh claim.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_claimed_turn(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindClaimedTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use sandbox_name <- decode.field(1, decode.optional(decode.string))
    decode.success(FindClaimedTurnRow(turn_id:, sandbox_name:))
  }

  "-- A superseded key is still a request, never a fresh claim.
select r.turn_id, t.sandbox_name
from sessions.claim_request r
join sessions.turn t on t.turn_id = r.turn_id
where r.claim_key = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_waiting_turn` query
/// defined in `./src/sessions/claim_turn/sql/lock_waiting_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockWaitingTurnRow {
  LockWaitingTurnRow(turn_id: String)
}

/// Refresh eligibility after taking the parent lock. A candidate seen in an
/// older snapshot might now have a live lease, a stop request or an answer. Only
/// a turn that no engine has had yet may take a sandbox of its own.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_waiting_turn(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(LockWaitingTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(LockWaitingTurnRow(turn_id:))
  }

  "-- Refresh eligibility after taking the parent lock. A candidate seen in an
-- older snapshot might now have a live lease, a stop request or an answer. Only
-- a turn that no engine has had yet may take a sandbox of its own.
select turn_id from sessions.turn
where turn_id = $1 and state = 'running' and stop_requested_at is null
  and (sandbox_name = $2 or (sandbox_name is null
    and (claim_key is null or $2 <> sessions.turn_sandbox(turn_id))))
  and (claim_key is null or lease_expires_at <= clock_timestamp())
  and (waiting_until is null or waiting_until <= clock_timestamp())
for update skip locked;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pending_operation` query
/// defined in `./src/sessions/claim_turn/sql/pending_operation.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PendingOperationRow {
  PendingOperationRow(operation_id: String)
}

/// Recheck *after* winning the running-sandbox index. A rival unseen in the
/// candidate snapshot could have acquired, used and ended its turn by now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pending_operation(
  db: pog.Connection,
  sandbox_name: String,
  arg_2: String,
) -> Result(pog.Returned(PendingOperationRow), pog.QueryError) {
  let decoder = {
    use operation_id <- decode.field(0, decode.string)
    decode.success(PendingOperationRow(operation_id:))
  }

  "-- Recheck *after* winning the running-sandbox index. A rival unseen in the
-- candidate snapshot could have acquired, used and ended its turn by now.
select operation_id from sessions.sandbox_operation
where sandbox_name = $1 and turn_id <> $2 and finished_at is null
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(sandbox_name))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Reserve the key permanently. A concurrent different key can win the
/// sandbox's unique index, in which case this whole transaction rolls back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn start_lease(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: Int,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Reserve the key permanently. A concurrent different key can win the
-- sandbox's unique index, in which case this whole transaction rolls back.
with reserved as (
  insert into sessions.claim_request (claim_key, turn_id)
  values ($2, $1)
  returning claim_key
)
update sessions.turn
set
  claim_key = (select claim_key from reserved),
  sandbox_name = $5,
  claim_number = $3,
  -- Give the new owner time to restore the journal. Neither a replay of the
  -- claim nor a renewal comes here. A takeover alone resolves no warning.
  progress_at = clock_timestamp(),
  waiting_until = null,
  lease_expires_at = clock_timestamp() + make_interval(secs => $4::int)
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_waiting_turn` query
/// defined in `./src/sessions/claim_turn/sql/take_waiting_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeWaitingTurnRow {
  TakeWaitingTurnRow(
    turn_id: String,
    main_sandbox: String,
    sandbox_name: String,
    counts_for: String,
  )
}

/// Lock the parent of the first candidate; recheck eligibility in a fresh
/// statement before giving the turn to an engine. A turn keeps the sandbox of
/// its first claim. Without sandboxes ($1 is false) every turn has the empty
/// name. A turn that began with it keeps it even if sandboxes are switched on.
///
/// Idle engines ask all the time, and a queue may be long. So the statement says
/// in which order to look, and no estimate of the planner changes it: the queue
/// is a query of its own, and a lateral query with a lock is asked once for each
/// turn of it. The first turn that is free and whose session can be locked ends
/// the walk. The checks are inside of the lateral query, below its lock: the
/// session of a turn that fails one is never locked.
///
/// People come first by `claim_order`. An engine that has few workers left asks
/// for their turns only ($3 is false). More than $2 automated turns of one person
/// at work keep a new one waiting, never one that an engine had before: it goes
/// on when its answer or its helpers are there.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_waiting_turn(
  db: pog.Connection,
  arg_1: Bool,
  arg_2: Int,
  arg_3: Bool,
) -> Result(pog.Returned(TakeWaitingTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use main_sandbox <- decode.field(1, decode.string)
    use sandbox_name <- decode.field(2, decode.string)
    use counts_for <- decode.field(3, decode.string)
    decode.success(TakeWaitingTurnRow(
      turn_id:,
      main_sandbox:,
      sandbox_name:,
      counts_for:,
    ))
  }

  "-- Lock the parent of the first candidate; recheck eligibility in a fresh
-- statement before giving the turn to an engine. A turn keeps the sandbox of
-- its first claim. Without sandboxes ($1 is false) every turn has the empty
-- name. A turn that began with it keeps it even if sandboxes are switched on.
--
-- Idle engines ask all the time, and a queue may be long. So the statement says
-- in which order to look, and no estimate of the planner changes it: the queue
-- is a query of its own, and a lateral query with a lock is asked once for each
-- turn of it. The first turn that is free and whose session can be locked ends
-- the walk. The checks are inside of the lateral query, below its lock: the
-- session of a turn that fails one is never locked.
--
-- People come first by `claim_order`. An engine that has few workers left asks
-- for their turns only ($3 is false). More than $2 automated turns of one person
-- at work keep a new one waiting, never one that an engine had before: it goes
-- on when its answer or its helpers are there.
select
  queue.turn_id,
  parent.main_sandbox,
  parent.sandbox_name,
  case when queue.claim_key is null then coalesce(queue.automated_for, '') else '' end
    as counts_for
from (
  select t.turn_id, t.session_id, t.claim_order, t.created_at, t.claim_key, t.sandbox_name,
    t.automated_for
  from sessions.turn t
  where t.state = 'running'
    and t.stop_requested_at is null
    and (t.claim_key is null or t.lease_expires_at <= clock_timestamp())
    -- A turn that waits for a person is nobody's until the deadline.
    and (t.waiting_until is null or t.waiting_until <= clock_timestamp())
    -- A turn that began in a sandbox needs sandboxes. While it waited for a
    -- person it gave up the name, so a claimed turn without a name began in one
    -- too.
    and ($1::bool or t.sandbox_name = ''
      or (t.sandbox_name is null and t.claim_key is null))
    and ($3::bool or t.automated_for is null)
    -- With <> ALL (ARRAY(...)), PostgreSQL 18 estimated one row for 10,001
    -- turns of one person and sorted the whole queue. NOT IN keeps the ordered
    -- index scan possible; automated_at_work excludes null and empty names.
    and (t.automated_for is null or t.claim_key is not null
      or t.automated_for not in (
        select person from sessions.automated_at_work where turns > $2::int
      ))
  order by t.claim_order, t.created_at, t.turn_id
  -- Every turn. A limit, even this one, lets the planner prefer a start without
  -- a sort, so the walk follows turn_running and reads no more than it needs.
  limit 9223372036854775807
) queue
cross join lateral (
  select s.sandbox_name as main_sandbox, chosen.name as sandbox_name
  from sessions.session s
  cross join lateral (
    -- A new conversation without files on its person's busy disk can work
    -- beside it in a sandbox of its own. Not beside the disk of a task, whose
    -- name starts with 'c-': its attempts need the files and wait.
    select case
      when not $1::bool then ''
      when queue.sandbox_name is null and queue.claim_key is null
        and not starts_with(s.sandbox_name, 'c-')
        and exists (
          select 1 from sessions.turn busy
          where busy.sandbox_name = s.sandbox_name and busy.sandbox_name <> ''
            and busy.state = 'running' and busy.turn_id <> queue.turn_id
        )
        and not exists (
          select 1 from sessions.turn earlier
          join sessions.sandbox_operation used on used.turn_id = earlier.turn_id
          where earlier.session_id = queue.session_id
            and used.sandbox_name = s.sandbox_name and used.action = 'command'
        )
      then sessions.turn_sandbox(queue.turn_id)
      else coalesce(queue.sandbox_name, s.sandbox_name)
    end as name
    -- Without this the planner would choose anew at every use of the name.
    offset 0
  ) chosen
  where s.session_id = queue.session_id
    -- Skip blocked candidates before taking locks or writing a provisional
    -- lease. Nothing blocks a turn without a sandbox.
    and (not $1::bool or queue.sandbox_name = '' or not exists (
      select 1 from sessions.sandbox_operation pending
      where pending.sandbox_name = chosen.name
        and pending.finished_at is null
        and pending.turn_id <> queue.turn_id
    ))
    -- Only this turn may resume in a busy sandbox. Reports use no sandbox. The
    -- empty name is no sandbox, so `<> ''` keeps a turn with it free. It is
    -- also what lets the index one_running_turn_per_sandbox answer.
    and (not $1::bool or not exists (
      select 1 from sessions.turn busy
      where busy.sandbox_name = chosen.name
        and busy.sandbox_name <> ''
        and busy.state = 'running'
        and busy.turn_id <> queue.turn_id
    ))
    -- A pre-upgrade engine could only have held the local sandbox. Don't
    -- start another local turn behind it, even if its parent is locked.
    and (not $1::bool
      or chosen.name <> 'local'
      or not exists (
        select 1 from sessions.turn busy
        where busy.state = 'running' and busy.turn_id <> queue.turn_id
          and busy.sandbox_name is null and busy.claim_key is not null
          and busy.waiting_until is null
          and (queue.claim_key is null
            or busy.lease_expires_at > clock_timestamp())
      ))
    -- The turns of a team have no person whose sandbox they stand beside.
    and (chosen.name <> sessions.turn_sandbox(queue.turn_id)
      or s.sandbox_name = ':turn'
      or sessions.turns_beside(s.sandbox_name, queue.turn_id) < $2::int)
  for update of s skip locked
) parent
order by queue.claim_order, queue.created_at, queue.turn_id
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.bool(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.bool(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `try_lock_claim_key` query
/// defined in `./src/sessions/claim_turn/sql/try_lock_claim_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TryLockClaimKeyRow {
  TryLockClaimKeyRow(acquired: Bool)
}

/// A retry must not skip its own uncommitted lease. Read the key in a fresh
/// statement after acquiring this lock; a hash collision only costs a retry.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn try_lock_claim_key(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(TryLockClaimKeyRow), pog.QueryError) {
  let decoder = {
    use acquired <- decode.field(0, decode.bool)
    decode.success(TryLockClaimKeyRow(acquired:))
  }

  "-- A retry must not skip its own uncommitted lease. Read the key in a fresh
-- statement after acquiring this lock; a hash collision only costs a retry.
select pg_try_advisory_xact_lock(hashtextextended($1::text, 0)) as acquired;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `turns_beside` query
/// defined in `./src/sessions/claim_turn/sql/turns_beside.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TurnsBesideRow {
  TurnsBesideRow(working: Int)
}

/// A fresh statement after the lock of the person, so it sees every rival.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn turns_beside(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(TurnsBesideRow), pog.QueryError) {
  let decoder = {
    use working <- decode.field(0, decode.int)
    decode.success(TurnsBesideRow(working:))
  }

  "-- A fresh statement after the lock of the person, so it sees every rival.
select sessions.turns_beside($1, $2) as working;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
