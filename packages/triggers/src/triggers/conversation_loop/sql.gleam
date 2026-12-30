//// This module contains the code to run the sql queries defined in
//// `./src/triggers/conversation_loop/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// The trigger row is already locked. This joins the ordinary inbox commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn accept_tick(
  db: pog.Connection,
  l_trigger_id: String,
  active_slot: Int,
  l_session_id: String,
  arg_4: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The trigger row is already locked. This joins the ordinary inbox commit.
with claimed as (
  update triggers.conversation_loop l
  set active_slot = $2
  where l.trigger_id = $1 and l.session_id = $3 and l.active_slot is null
    and l.terminal_reason is null
    and exists (
      select 1 from triggers.trigger t where t.id = l.trigger_id
        and not t.paused and t.removed_at is null
    )
    and exists (
      select 1 from triggers.run r where r.trigger_id = l.trigger_id
        and r.slot = $2 and r.state = 'due'
    )
  returning l.trigger_id
)
update triggers.run r
set state = 'sent', session_id = $3, message_sequence = $4, conversation = t.conversation
from claimed c join triggers.trigger t on t.id = c.trigger_id
where r.trigger_id = c.trigger_id and r.slot = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(l_trigger_id))
  |> pog.parameter(pog.int(active_slot))
  |> pog.parameter(pog.text(l_session_id))
  |> pog.parameter(pog.int(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `add_loop` query
/// defined in `./src/triggers/conversation_loop/sql/add_loop.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_loop(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: Int,
  arg_5: Int,
  arg_6: Int,
  arg_7: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into triggers.conversation_loop (
  trigger_id, session_id, max_ticks, spend_micro, min_seconds, max_seconds,
  interval_seconds, stop_condition
)
values ($1, $2, $3, $4, $5, $6, $5, nullif($7, ''));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.parameter(pog.int(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `can_judge` query
/// defined in `./src/triggers/conversation_loop/sql/can_judge.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CanJudgeRow {
  CanJudgeRow(trigger_id: String)
}

/// Runs the `can_judge` query
/// defined in `./src/triggers/conversation_loop/sql/can_judge.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn can_judge(
  db: pog.Connection,
  l_trigger_id: String,
  l_active_slot: Int,
) -> Result(pog.Returned(CanJudgeRow), pog.QueryError) {
  let decoder = {
    use trigger_id <- decode.field(0, decode.string)
    decode.success(CanJudgeRow(trigger_id:))
  }

  "select l.trigger_id
from triggers.conversation_loop l join triggers.trigger t on t.id = l.trigger_id
where l.trigger_id = $1 and l.active_slot = $2 and l.terminal_reason is null
  and t.removed_at is null and not t.paused;
"
  |> pog.query
  |> pog.parameter(pog.text(l_trigger_id))
  |> pog.parameter(pog.int(l_active_slot))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_trigger` query
/// defined in `./src/triggers/conversation_loop/sql/lock_trigger.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockTriggerRow {
  LockTriggerRow(id: String)
}

/// The same lock orders intake, cancellation, firing and loop resolution.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_trigger(
  db: pog.Connection,
  id: String,
) -> Result(pog.Returned(LockTriggerRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(LockTriggerRow(id:))
  }

  "-- The same lock orders intake, cancellation, firing and loop resolution.
select id from triggers.trigger where id = $1 for update;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pending_ticks` query
/// defined in `./src/triggers/conversation_loop/sql/pending_ticks.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PendingTicksRow {
  PendingTicksRow(
    trigger_id: String,
    slot: Int,
    session_id: String,
    sequence: Int,
    max_ticks: Int,
    spend_micro: Int,
    min_seconds: Int,
    max_seconds: Int,
    interval_seconds: Int,
    completed_ticks: Int,
    stop_condition: Option(String),
    reply_digest: Option(String),
    terminal_reason: Option(String),
    loop_spend_blocked: Bool,
  )
}

/// Rotate through long-running turns without starving new results.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pending_ticks(
  db: pog.Connection,
) -> Result(pog.Returned(PendingTicksRow), pog.QueryError) {
  let decoder = {
    use trigger_id <- decode.field(0, decode.string)
    use slot <- decode.field(1, decode.int)
    use session_id <- decode.field(2, decode.string)
    use sequence <- decode.field(3, decode.int)
    use max_ticks <- decode.field(4, decode.int)
    use spend_micro <- decode.field(5, decode.int)
    use min_seconds <- decode.field(6, decode.int)
    use max_seconds <- decode.field(7, decode.int)
    use interval_seconds <- decode.field(8, decode.int)
    use completed_ticks <- decode.field(9, decode.int)
    use stop_condition <- decode.field(10, decode.optional(decode.string))
    use reply_digest <- decode.field(11, decode.optional(decode.string))
    use terminal_reason <- decode.field(12, decode.optional(decode.string))
    use loop_spend_blocked <- decode.field(13, decode.bool)
    decode.success(PendingTicksRow(
      trigger_id:,
      slot:,
      session_id:,
      sequence:,
      max_ticks:,
      spend_micro:,
      min_seconds:,
      max_seconds:,
      interval_seconds:,
      completed_ticks:,
      stop_condition:,
      reply_digest:,
      terminal_reason:,
      loop_spend_blocked:,
    ))
  }

  "-- Rotate through long-running turns without starving new results.
with found as (
  select r.trigger_id, r.slot
  from triggers.conversation_loop l
  join triggers.trigger t on t.id = l.trigger_id
  join triggers.run r on r.trigger_id = l.trigger_id and r.slot = l.active_slot
  where not t.paused or l.terminal_reason is not null
  order by r.looked_at nulls first, r.planned_at
  limit 100
  for update of r skip locked
), looked as (
  update triggers.run r set looked_at = now()
  from found f where r.trigger_id = f.trigger_id and r.slot = f.slot
  returning r.trigger_id, r.slot, r.message_sequence, r.loop_spend_blocked
)
select l.trigger_id, r.slot, l.session_id, coalesce(r.message_sequence, 0) as sequence,
  l.max_ticks, l.spend_micro, l.min_seconds, l.max_seconds,
  l.interval_seconds, l.completed_ticks, l.stop_condition, l.reply_digest,
  l.terminal_reason, r.loop_spend_blocked
from looked r join triggers.conversation_loop l on l.trigger_id = r.trigger_id
where l.active_slot = r.slot;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Only an unsent tick can fail delivery. A stale sender cannot end an
/// admitted tick or cancel a schedule that was paused while it asked permission.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn refuse_tick(
  db: pog.Connection,
  r_trigger_id: String,
  r_slot: Int,
  terminal_reason: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Only an unsent tick can fail delivery. A stale sender cannot end an
-- admitted tick or cancel a schedule that was paused while it asked permission.
with refused as (
  update triggers.run r
  set state = 'refused', note = $3, ended_at = now()
  from triggers.trigger t
  where r.trigger_id = $1 and r.slot = $2 and r.state = 'due'
    and t.id = r.trigger_id and not t.paused and t.removed_at is null
  returning r.trigger_id
)
update triggers.conversation_loop l
set terminal_reason = $3
from refused r
where l.trigger_id = r.trigger_id and l.terminal_reason is null;
"
  |> pog.query
  |> pog.parameter(pog.text(r_trigger_id))
  |> pog.parameter(pog.int(r_slot))
  |> pog.parameter(pog.text(terminal_reason))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `replay_tick` query
/// defined in `./src/triggers/conversation_loop/sql/replay_tick.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReplayTickRow {
  ReplayTickRow(slot: Int)
}

/// A matching inbox key alone is not proof that the scheduler admitted it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn replay_tick(
  db: pog.Connection,
  r_trigger_id: String,
  r_slot: Int,
  r_session_id: String,
  r_message_sequence: Int,
) -> Result(pog.Returned(ReplayTickRow), pog.QueryError) {
  let decoder = {
    use slot <- decode.field(0, decode.int)
    decode.success(ReplayTickRow(slot:))
  }

  "-- A matching inbox key alone is not proof that the scheduler admitted it.
select r.slot
from triggers.run r
join triggers.conversation_loop l on l.trigger_id = r.trigger_id and l.active_slot = r.slot
join triggers.trigger t on t.id = r.trigger_id
where r.trigger_id = $1 and r.slot = $2 and r.session_id = $3 and r.message_sequence = $4
  and l.terminal_reason is null and t.removed_at is null and not t.paused;
"
  |> pog.query
  |> pog.parameter(pog.text(r_trigger_id))
  |> pog.parameter(pog.int(r_slot))
  |> pog.parameter(pog.text(r_session_id))
  |> pog.parameter(pog.int(r_message_sequence))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Only the hub resolving the current receipt can advance the loop. A
/// concurrent removal wins over a verdict and cannot acquire a new next time.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn resolve_tick(
  db: pog.Connection,
  r_trigger_id: String,
  r_slot: Int,
  arg_3: Int,
  arg_4: Int,
  arg_5: String,
  arg_6: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Only the hub resolving the current receipt can advance the loop. A
-- concurrent removal wins over a verdict and cannot acquire a new next time.
with finished as (
  update triggers.conversation_loop l
  set active_slot = null, completed_ticks = completed_ticks + 1,
    interval_seconds = $4, reply_digest = nullif($5, ''),
    terminal_reason = coalesce(terminal_reason, case when exists (
      select 1 from triggers.run r
      where r.trigger_id = $1 and r.slot = $2 and r.loop_spend_blocked
    ) then 'spend_limit' else nullif($6, '') end)
  where l.trigger_id = $1 and l.active_slot = $2
  returning l.trigger_id, l.terminal_reason
), ended as (
  update triggers.run r set ended_at = now()
  from finished f where r.trigger_id = f.trigger_id and r.slot = $2
)
update triggers.trigger t
set next_at = case when f.terminal_reason is null then to_timestamp($3::bigint) end,
  next_wall = case when f.terminal_reason is null then $3::bigint end
from finished f where t.id = f.trigger_id;
"
  |> pog.query
  |> pog.parameter(pog.text(r_trigger_id))
  |> pog.parameter(pog.int(r_slot))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
