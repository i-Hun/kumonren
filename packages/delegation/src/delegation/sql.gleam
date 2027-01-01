//// This module contains the code to run the sql queries defined in
//// `./src/delegation/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Runs the `add_consultation` query
/// defined in `./src/delegation/sql/add_consultation.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_consultation(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: Int,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into delegation.consultation (turn_id, request_id, digest, deadline, target)
values ($1, $2, $3, clock_timestamp() + $4::int * interval '1 second', $5::text)
on conflict (request_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Add the parts of this call together, regardless of their number.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_parts(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: List(Int),
  arg_4: List(String),
  arg_5: List(String),
  arg_6: List(String),
  arg_7: List(String),
  arg_8: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Add the parts of this call together, regardless of their number.
insert into delegation.part (
  lead_turn_id, call_id, position, task_id, session_id, title, instructions, agent, initial_id
)
select $1, $2, p.*, replace(gen_random_uuid()::text, '-', '')
from unnest($3::integer[], $4::text[], $5::text[], $6::text[], $7::text[], $8::text[]) as p;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_5))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_6))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_7))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_8))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A concurrent retry waits here, then compares the stored call.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_split(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
  arg_8: String,
  arg_9: Bool,
  arg_10: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A concurrent retry waits here, then compares the stored call.
insert into delegation.split (
  lead_turn_id,
  call_id,
  lead_session_id,
  person,
  team,
  digest,
  lead_agent,
  lead_model,
  background,
  deadline
)
values (
  $1, $2, $3, $4, $5, $6, $7, $8, $9,
  clock_timestamp() + $10::int * interval '1 second'
)
on conflict (lead_turn_id, call_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.parameter(pog.bool(arg_9))
  |> pog.parameter(pog.int(arg_10))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The caller holds the split lock. Only one continuation can follow a stop.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn advance_attempt(
  db: pog.Connection,
  p_task_id: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The caller holds the split lock. Only one continuation can follow a stop.
with added as (
  insert into delegation.attempt(task_id, previous_id, turn_id)
  select p.task_id, $2, $3 from delegation.part p
  join delegation.split s on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
  where p.task_id = $1 and s.background and s.deadline > clock_timestamp()
    and coalesce((select a.turn_id from delegation.attempt a
      where a.task_id = p.task_id order by ordinal desc limit 1), nullif(p.initial_id, ''), $2) = $2
  on conflict (previous_id) do nothing returning task_id
)
update delegation.split s set generation = generation + 1, closed_at = null
from delegation.part p join added using (task_id)
where s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id;
"
  |> pog.query
  |> pog.parameter(pog.text(p_task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `answer_consultation` query
/// defined in `./src/delegation/sql/answer_consultation.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn answer_consultation(
  db: pog.Connection,
  turn_id: String,
  request_id: String,
  digest: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update delegation.consultation
set answered_at = clock_timestamp()
where turn_id = $1 and request_id = $2 and digest = $3
  and answered_at is null and deadline > clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(request_id))
  |> pog.parameter(pog.text(digest))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The original held call binds its split and, by cascade, its parts.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bind_legacy(
  db: pog.Connection,
  lead_turn_id: String,
  call_id: String,
  digest: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The original held call binds its split and, by cascade, its parts.
update delegation.split
set call_id = $2
where lead_turn_id = $1 and call_id = '' and digest = $3
  and not background and closed_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(lead_turn_id))
  |> pog.parameter(pog.text(call_id))
  |> pog.parameter(pog.text(digest))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `bound_parts` query
/// defined in `./src/delegation/sql/bound_parts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type BoundPartsRow {
  BoundPartsRow(task_id: String, person: String)
}

/// Runs the `bound_parts` query
/// defined in `./src/delegation/sql/bound_parts.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bound_parts(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: String,
) -> Result(pog.Returned(BoundPartsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use person <- decode.field(1, decode.string)
    decode.success(BoundPartsRow(task_id:, person:))
  }

  "select p.task_id, s.person
from delegation.part p
join delegation.split s on s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
where s.closed_at is null
  and (
    p.session_id = any($1::text[])
    or coalesce(nullif(p.agent, ''), split_part(s.lead_agent, ':', 1)) = $2::text
  );
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `close_seen` query
/// defined in `./src/delegation/sql/close_seen.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_seen(
  db: pog.Connection,
  lead_turn_id: String,
  call_id: String,
  generation: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update delegation.split set closed_at = clock_timestamp()
where lead_turn_id = $1 and call_id = $2 and generation = $3 and closed_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(lead_turn_id))
  |> pog.parameter(pog.text(call_id))
  |> pog.parameter(pog.int(generation))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `close_split` query
/// defined in `./src/delegation/sql/close_split.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_split(
  db: pog.Connection,
  lead_turn_id: String,
  call_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update delegation.split
set closed_at = clock_timestamp()
where lead_turn_id = $1 and call_id = $2 and closed_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(lead_turn_id))
  |> pog.parameter(pog.text(call_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `current_attempts` query
/// defined in `./src/delegation/sql/current_attempts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CurrentAttemptsRow {
  CurrentAttemptsRow(latest: String)
}

/// One slot per supplied session, even when it has no continuation.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn current_attempts(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(CurrentAttemptsRow), pog.QueryError) {
  let decoder = {
    use latest <- decode.field(0, decode.string)
    decode.success(CurrentAttemptsRow(latest:))
  }

  "-- One slot per supplied session, even when it has no continuation.
select coalesce((
  select a.turn_id from delegation.attempt a
  where a.task_id = p.task_id order by a.ordinal desc limit 1
), '') as latest
from unnest($1::text[]) with ordinality as requested(session_id, position)
left join delegation.part p on p.session_id = requested.session_id
order by requested.position;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Erase the work but keep the link to the turn that pays for it, and the agent of
/// each part, because the card of a part can run again.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_titles(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Erase the work but keep the link to the turn that pays for it, and the agent of
-- each part, because the card of a part can run again.
with erased as (
  update delegation.command c set response = ''
  from delegation.part p join delegation.split s
    on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
  where c.task_id = p.task_id
    and (s.lead_session_id = any($1::text[]) or p.session_id = any($1::text[]))
)
update delegation.part p
set title = '', instructions = ''
from delegation.split s
where s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
  and (s.lead_session_id = any($1::text[]) or p.session_id = any($1::text[]));
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `executor_history` query
/// defined in `./src/delegation/sql/executor_history.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ExecutorHistoryRow {
  ExecutorHistoryRow(previous_id: String)
}

/// Runs the `executor_history` query
/// defined in `./src/delegation/sql/executor_history.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn executor_history(
  db: pog.Connection,
  p_session_id: String,
) -> Result(pog.Returned(ExecutorHistoryRow), pog.QueryError) {
  let decoder = {
    use previous_id <- decode.field(0, decode.string)
    decode.success(ExecutorHistoryRow(previous_id:))
  }

  "select a.previous_id from delegation.attempt a
join delegation.part p on p.task_id = a.task_id
where p.session_id = $1 order by ordinal;
"
  |> pog.query
  |> pog.parameter(pog.text(p_session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `executor_ids` query
/// defined in `./src/delegation/sql/executor_ids.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ExecutorIdsRow {
  ExecutorIdsRow(initial_id: String, latest: String)
}

/// Runs the `executor_ids` query
/// defined in `./src/delegation/sql/executor_ids.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn executor_ids(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ExecutorIdsRow), pog.QueryError) {
  let decoder = {
    use initial_id <- decode.field(0, decode.string)
    use latest <- decode.field(1, decode.string)
    decode.success(ExecutorIdsRow(initial_id:, latest:))
  }

  "select p.initial_id, coalesce((select a.turn_id from delegation.attempt a
  where a.task_id = p.task_id order by a.ordinal desc limit 1), '') as latest
from delegation.part p where p.session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `expire_consultations` query
/// defined in `./src/delegation/sql/expire_consultations.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn expire_consultations(
  db: pog.Connection,
  target: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update delegation.consultation
set deadline = clock_timestamp()
where target = $1 and answered_at is null and deadline > clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(target))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_executor` query
/// defined in `./src/delegation/sql/find_executor.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindExecutorRow {
  FindExecutorRow(session_id: String)
}

/// Runs the `find_executor` query
/// defined in `./src/delegation/sql/find_executor.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_executor(
  db: pog.Connection,
  p_task_id: String,
  arg_2: String,
) -> Result(pog.Returned(FindExecutorRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(FindExecutorRow(session_id:))
  }

  "select p.session_id from delegation.part p
where p.task_id = $1 and p.lead_turn_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(p_task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `leads` query
/// defined in `./src/delegation/sql/leads.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LeadsRow {
  LeadsRow(name: String, session_id: String)
}

/// The conversations that led to each of these parts: the one that split it off,
/// and so on where that one is a part itself. A part is named by its card or its
/// conversation. Closed splits count too.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn leads(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(LeadsRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    decode.success(LeadsRow(name:, session_id:))
  }

  "-- The conversations that led to each of these parts: the one that split it off,
-- and so on where that one is a part itself. A part is named by its card or its
-- conversation. Closed splits count too.
with recursive above(name, session_id) as (
  select n.name, s.lead_session_id
  from unnest($1::text[]) as n(name)
  join delegation.part p on p.task_id = n.name or p.session_id = n.name
  join delegation.split s on s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
  union
  select a.name, s.lead_session_id
  from above a
  join delegation.part p on p.session_id = a.session_id
  join delegation.split s on s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
)
select coalesce(name, '') as name, coalesce(session_id, '') as session_id
from above;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_background` query
/// defined in `./src/delegation/sql/lock_background.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockBackgroundRow {
  LockBackgroundRow(
    session_id: String,
    task_id: String,
    expired: Bool,
    attempt: String,
  )
}

/// The lead holds its own session and turn, never a child's. Lock open calls
/// in one order, then read executor ends in a fresh statement after the wait.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_background(
  db: pog.Connection,
  s_lead_turn_id: String,
) -> Result(pog.Returned(LockBackgroundRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use task_id <- decode.field(1, decode.string)
    use expired <- decode.field(2, decode.bool)
    use attempt <- decode.field(3, decode.string)
    decode.success(LockBackgroundRow(session_id:, task_id:, expired:, attempt:))
  }

  "-- The lead holds its own session and turn, never a child's. Lock open calls
-- in one order, then read executor ends in a fresh statement after the wait.
select p.session_id, p.task_id, s.deadline <= clock_timestamp() as expired,
  coalesce((select a.turn_id from delegation.attempt a
    where a.task_id = p.task_id order by ordinal desc limit 1), p.initial_id) as attempt
from delegation.split s
join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
where s.lead_turn_id = $1 and s.background and s.closed_at is null
order by s.call_id, p.position
for update of s;
"
  |> pog.query
  |> pog.parameter(pog.text(s_lead_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_executor_split` query
/// defined in `./src/delegation/sql/lock_executor_split.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockExecutorSplitRow {
  LockExecutorSplitRow(lead_turn_id: String)
}

/// Ends of siblings can commit together. An end and a lead checking for
/// deliveries cannot pass each other between the check and either commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_executor_split(
  db: pog.Connection,
  p_session_id: String,
) -> Result(pog.Returned(LockExecutorSplitRow), pog.QueryError) {
  let decoder = {
    use lead_turn_id <- decode.field(0, decode.string)
    decode.success(LockExecutorSplitRow(lead_turn_id:))
  }

  "-- Ends of siblings can commit together. An end and a lead checking for
-- deliveries cannot pass each other between the check and either commit.
select s.lead_turn_id
from delegation.part p
join delegation.split s on s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
where p.session_id = $1 and s.background and s.closed_at is null
for share of s;
"
  |> pog.query
  |> pog.parameter(pog.text(p_session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_group` query
/// defined in `./src/delegation/sql/lock_group.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockGroupRow {
  LockGroupRow(generation: Int, live: Bool)
}

/// Runs the `lock_group` query
/// defined in `./src/delegation/sql/lock_group.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_group(
  db: pog.Connection,
  s_lead_turn_id: String,
  s_call_id: String,
) -> Result(pog.Returned(LockGroupRow), pog.QueryError) {
  let decoder = {
    use generation <- decode.field(0, decode.int)
    use live <- decode.field(1, decode.bool)
    decode.success(LockGroupRow(generation:, live:))
  }

  "select s.generation, s.deadline > clock_timestamp() as live
from delegation.split s where s.lead_turn_id = $1 and s.call_id = $2
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(s_lead_turn_id))
  |> pog.parameter(pog.text(s_call_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `open_deadline` query
/// defined in `./src/delegation/sql/open_deadline.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpenDeadlineRow {
  OpenDeadlineRow(deadline: String)
}

/// Only a blocking call can keep the lead waiting.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn open_deadline(
  db: pog.Connection,
  lead_turn_id: String,
) -> Result(pog.Returned(OpenDeadlineRow), pog.QueryError) {
  let decoder = {
    use deadline <- decode.field(0, decode.string)
    decode.success(OpenDeadlineRow(deadline:))
  }

  "-- Only a blocking call can keep the lead waiting.
select to_char(deadline at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
  as deadline
from delegation.split
where lead_turn_id = $1 and not background and closed_at is null
order by deadline
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(lead_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `open_parts` query
/// defined in `./src/delegation/sql/open_parts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpenPartsRow {
  OpenPartsRow(parts: Int)
}

/// All open calls in the tree share the original turn's allowance for answers.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn open_parts(
  db: pog.Connection,
  s_lead_turn_id: String,
) -> Result(pog.Returned(OpenPartsRow), pog.QueryError) {
  let decoder = {
    use parts <- decode.field(0, decode.int)
    decode.success(OpenPartsRow(parts:))
  }

  "-- All open calls in the tree share the original turn's allowance for answers.
with recursive parts as (
  select p.task_id, p.initial_id
  from delegation.split s
  join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
  where s.lead_turn_id = $1 and s.closed_at is null
  union
  select p.task_id, p.initial_id
  from parts parent
  left join lateral (
    select a.turn_id from delegation.attempt a
    where a.task_id = parent.task_id order by a.ordinal desc limit 1
  ) attempt on true
  join delegation.split s on s.lead_turn_id = coalesce(attempt.turn_id, parent.initial_id)
  join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
  where s.closed_at is null
)
select count(*) as parts from parts;
"
  |> pog.query
  |> pog.parameter(pog.text(s_lead_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `part_session` query
/// defined in `./src/delegation/sql/part_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PartSessionRow {
  PartSessionRow(session_id: String)
}

/// The conversation of the executor of a card, none for a card that no turn split off.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn part_session(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(PartSessionRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(PartSessionRow(session_id:))
  }

  "-- The conversation of the executor of a card, none for a card that no turn split off.
select session_id from delegation.part where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `parts_of_leads` query
/// defined in `./src/delegation/sql/parts_of_leads.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PartsOfLeadsRow {
  PartsOfLeadsRow(task_id: String, session_id: String)
}

/// The parts that the turns of these conversations made, and so on where a part
/// split its own work. Closed splits count too. `union` drops a part that was
/// already found, so a circle ends.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn parts_of_leads(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(PartsOfLeadsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    decode.success(PartsOfLeadsRow(task_id:, session_id:))
  }

  "-- The parts that the turns of these conversations made, and so on where a part
-- split its own work. Closed splits count too. `union` drops a part that was
-- already found, so a circle ends.
with recursive below(task_id, session_id) as (
  select p.task_id, p.session_id
  from delegation.split s
  join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
  where s.lead_session_id = any($1::text[])
  union
  select p.task_id, p.session_id
  from below b
  join delegation.split s on s.lead_session_id = b.session_id
  join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
)
select coalesce(task_id, '') as task_id, coalesce(session_id, '') as session_id
from below;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_command` query
/// defined in `./src/delegation/sql/read_command.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadCommandRow {
  ReadCommandRow(digest: String, response: String)
}

/// Runs the `read_command` query
/// defined in `./src/delegation/sql/read_command.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_command(
  db: pog.Connection,
  lead_turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(ReadCommandRow), pog.QueryError) {
  let decoder = {
    use digest <- decode.field(0, decode.string)
    use response <- decode.field(1, decode.string)
    decode.success(ReadCommandRow(digest:, response:))
  }

  "select digest, response from delegation.command where lead_turn_id = $1 and command_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(lead_turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_consultation` query
/// defined in `./src/delegation/sql/read_consultation.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadConsultationRow {
  ReadConsultationRow(digest: String, answered: Bool, expired: Bool)
}

/// Runs the `read_consultation` query
/// defined in `./src/delegation/sql/read_consultation.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_consultation(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(ReadConsultationRow), pog.QueryError) {
  let decoder = {
    use digest <- decode.field(0, decode.string)
    use answered <- decode.field(1, decode.bool)
    use expired <- decode.field(2, decode.bool)
    decode.success(ReadConsultationRow(digest:, answered:, expired:))
  }

  "select digest, answered_at is not null as answered,
       deadline <= clock_timestamp() as expired
from delegation.consultation
where turn_id = $1 and request_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_split` query
/// defined in `./src/delegation/sql/read_split.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadSplitRow {
  ReadSplitRow(
    lead_turn_id: String,
    call_id: String,
    lead_session_id: String,
    person: String,
    team: String,
    digest: String,
    lead_agent: String,
    lead_model: Option(String),
    background: Bool,
    generation: Int,
    deadline: String,
    expired: Bool,
    closed: Bool,
    position: Int,
    task_id: String,
    session_id: String,
    title: String,
    instructions: String,
    agent: String,
  )
}

/// Read a call and its parts in one snapshot: a legacy call can change keys.
/// All scans use the same projection, grouped by call, earliest deadline first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_split(
  db: pog.Connection,
  arg_1: String,
  s_lead_turn_id: String,
  arg_3: String,
) -> Result(pog.Returned(ReadSplitRow), pog.QueryError) {
  let decoder = {
    use lead_turn_id <- decode.field(0, decode.string)
    use call_id <- decode.field(1, decode.string)
    use lead_session_id <- decode.field(2, decode.string)
    use person <- decode.field(3, decode.string)
    use team <- decode.field(4, decode.string)
    use digest <- decode.field(5, decode.string)
    use lead_agent <- decode.field(6, decode.string)
    use lead_model <- decode.field(7, decode.optional(decode.string))
    use background <- decode.field(8, decode.bool)
    use generation <- decode.field(9, decode.int)
    use deadline <- decode.field(10, decode.string)
    use expired <- decode.field(11, decode.bool)
    use closed <- decode.field(12, decode.bool)
    use position <- decode.field(13, decode.int)
    use task_id <- decode.field(14, decode.string)
    use session_id <- decode.field(15, decode.string)
    use title <- decode.field(16, decode.string)
    use instructions <- decode.field(17, decode.string)
    use agent <- decode.field(18, decode.string)
    decode.success(ReadSplitRow(
      lead_turn_id:,
      call_id:,
      lead_session_id:,
      person:,
      team:,
      digest:,
      lead_agent:,
      lead_model:,
      background:,
      generation:,
      deadline:,
      expired:,
      closed:,
      position:,
      task_id:,
      session_id:,
      title:,
      instructions:,
      agent:,
    ))
  }

  "-- Read a call and its parts in one snapshot: a legacy call can change keys.
-- All scans use the same projection, grouped by call, earliest deadline first.
select
  s.lead_turn_id,
  s.call_id,
  s.lead_session_id,
  s.person,
  s.team,
  s.digest,
  s.lead_agent,
  s.lead_model,
  s.background,
  s.generation,
  to_char(s.deadline at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
    as deadline,
  coalesce(s.closed_at, statement_timestamp()) >= s.deadline as expired,
  s.closed_at is not null as closed,
  p.position, p.task_id, p.session_id, p.title, p.instructions, p.agent
from delegation.split s
join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
where ($1::text = 'call' and s.lead_turn_id = $2 and s.call_id = $3)
   or ($1 = 'executor' and (s.lead_turn_id, s.call_id) = (
     select lead_turn_id, call_id from delegation.part where session_id = $2
   ))
   or ($1 = 'led' and s.lead_session_id = $2)
   or ($1 = 'open' and s.closed_at is null)
   or ($1 = 'background' and s.closed_at is null and s.background and s.lead_turn_id = $2)
order by s.deadline, s.lead_turn_id, s.call_id, p.position;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(s_lead_turn_id))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `save_command` query
/// defined in `./src/delegation/sql/save_command.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_command(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into delegation.command(lead_turn_id, command_key, task_id, attempt_id, action, digest, response)
values ($1, $2, $3, $4, $5, $6, $7);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `shared_bills` query
/// defined in `./src/delegation/sql/shared_bills.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SharedBillsRow {
  SharedBillsRow(is_part: Bool, leads: List(String))
}

/// A split shares the lead's bill with the first attempt of each part.
/// Closing a call or erasing its text does not change who paid.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn shared_bills(
  db: pog.Connection,
  arg_1: String,
  arg_2: List(String),
) -> Result(pog.Returned(SharedBillsRow), pog.QueryError) {
  let decoder = {
    use is_part <- decode.field(0, decode.bool)
    use leads <- decode.field(1, decode.list(decode.string))
    decode.success(SharedBillsRow(is_part:, leads:))
  }

  "-- A split shares the lead's bill with the first attempt of each part.
-- Closing a call or erasing its text does not change who paid.
select
  exists (select 1 from delegation.part where task_id = $1) as is_part,
  array(
    select distinct lead_turn_id from delegation.split
    where lead_turn_id = any($2::text[])
  ) as leads;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
