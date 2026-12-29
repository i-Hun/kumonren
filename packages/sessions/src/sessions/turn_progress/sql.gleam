//// This module contains the code to run the sql queries defined in
//// `./src/sessions/turn_progress/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `advance` query
/// defined in `./src/sessions/turn_progress/sql/advance.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AdvanceRow {
  AdvanceRow(warned: Bool)
}

/// The caller holds both locks. Signal the end of an incident only once.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn advance(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
  arg_3: Int,
  arg_4: String,
  arg_5: String,
  arg_6: Int,
  arg_7: Int,
  arg_8: Bool,
) -> Result(pog.Returned(AdvanceRow), pog.QueryError) {
  let decoder = {
    use warned <- decode.field(0, decode.bool)
    decode.success(AdvanceRow(warned:))
  }

  "-- The caller holds both locks. Signal the end of an incident only once.
with previous as materialized (
  select turn_id, warned_at is not null as warned,
         coalesce(nullif($5::text, '')::timestamptz, clock_timestamp()) as made_at
  from sessions.turn where turn_id = $1
    -- The journal and a session summary cannot own the same request key.
    and not exists (
      select 1 from sessions.summary
      where writer_id = $1 and request_key = nullif($4::text, '')
    )
)
update sessions.turn t
set progress_at = p.made_at, progress_step = $2, warned_at = null,
    -- Only a journal write changes the set of outstanding local calls.
    local_until = case when $4::text = '' then t.local_until
                       else to_timestamp(nullif($7::bigint, 0) / 1000000.0) end,
    local_unknown = t.local_unknown or $8::boolean,
    protected_until = case
      when $6::bigint > 0 then to_timestamp($6::bigint / 1000000.0)
      when $3::int > 0 then p.made_at + make_interval(secs => $3::int)
    end
from previous p where t.turn_id = p.turn_id
returning p.warned;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.int(arg_6))
  |> pog.parameter(pog.int(arg_7))
  |> pog.parameter(pog.bool(arg_8))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `begin_dispatch` query
/// defined in `./src/sessions/turn_progress/sql/begin_dispatch.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type BeginDispatchRow {
  BeginDispatchRow(turn_id: String)
}

/// Both claim locks are held. A repeat cannot move the deadline.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn begin_dispatch(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(BeginDispatchRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(BeginDispatchRow(turn_id:))
  }

  "-- Both claim locks are held. A repeat cannot move the deadline.
insert into sessions.turn_dispatch (turn_id, call_id, claim_number, deadline)
select turn_id, $2, claim_number, clock_timestamp() + make_interval(secs => $3::int)
from sessions.turn where turn_id = $1
on conflict do nothing
returning turn_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `due_turns` query
/// defined in `./src/sessions/turn_progress/sql/due_turns.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DueTurnsRow {
  DueTurnsRow(turn_id: String, claim_number: Int)
}

/// Hints only. The owner and deadlines are checked again under both locks.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn due_turns(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(DueTurnsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use claim_number <- decode.field(1, decode.int)
    decode.success(DueTurnsRow(turn_id:, claim_number:))
  }

  "-- Hints only. The owner and deadlines are checked again under both locks.
select turn_id, claim_number from sessions.turn t
where state = 'running' and stop_requested_at is null and waiting_until is null
  and lease_expires_at > clock_timestamp()
  -- A model may have answered during grace or before its maximum duration.
  and (warned_at is not null or (
    progress_at + make_interval(secs => $1::int) <= statement_timestamp()
    and (progress_step = 'model' or protected_until is null or protected_until <= statement_timestamp())
    and (local_until is null or local_until <= statement_timestamp())
    and not exists (
      select 1 from sessions.turn_dispatch d
      where d.turn_id = t.turn_id and d.claim_number = t.claim_number
        and d.deadline > statement_timestamp()
    )
  ))
order by progress_at, turn_id;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `end_dispatch` query
/// defined in `./src/sessions/turn_progress/sql/end_dispatch.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EndDispatchRow {
  EndDispatchRow(turn_id: String)
}

/// A late response cannot end another owner's window.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn end_dispatch(
  db: pog.Connection,
  d_turn_id: String,
  d_call_id: String,
) -> Result(pog.Returned(EndDispatchRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(EndDispatchRow(turn_id:))
  }

  "-- A late response cannot end another owner's window.
update sessions.turn_dispatch d set deadline = null
from sessions.turn t
where d.turn_id = $1 and d.call_id = $2 and d.deadline is not null
  and t.turn_id = d.turn_id and t.claim_number = d.claim_number
returning d.turn_id;
"
  |> pog.query
  |> pog.parameter(pog.text(d_turn_id))
  |> pog.parameter(pog.text(d_call_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `fence` query
/// defined in `./src/sessions/turn_progress/sql/fence.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FenceRow {
  FenceRow(turn_id: String)
}

/// Keep the old key, claim number and sandbox binding. Only normal takeover
/// can issue another grant. An unknown effect must not be woken by a timer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn fence(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(FenceRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(FenceRow(turn_id:))
  }

  "-- Keep the old key, claim number and sandbox binding. Only normal takeover
-- can issue another grant. An unknown effect must not be woken by a timer.
update sessions.turn
set lease_expires_at = clock_timestamp(),
    stall_recoveries = stall_recoveries + case when $2::text = '' then 1 else 0 end,
    pause_reason = nullif($2::text, ''),
    waiting_until = case when $2::text <> '' then 'infinity'::timestamptz end
where turn_id = $1 and lease_expires_at > clock_timestamp()
returning turn_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `recheck` query
/// defined in `./src/sessions/turn_progress/sql/recheck.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RecheckRow {
  RecheckRow(
    progress_step: String,
    warned: Bool,
    stall_recoveries: Int,
    local_unknown: Bool,
    since: String,
    eligible: Bool,
  )
}

/// Read a fresh snapshot after the session and turn locks, including the clock.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn recheck(
  db: pog.Connection,
  arg_1: Int,
  arg_2: Int,
  turn_id: String,
  claim_number: Int,
) -> Result(pog.Returned(RecheckRow), pog.QueryError) {
  let decoder = {
    use progress_step <- decode.field(0, decode.string)
    use warned <- decode.field(1, decode.bool)
    use stall_recoveries <- decode.field(2, decode.int)
    use local_unknown <- decode.field(3, decode.bool)
    use since <- decode.field(4, decode.string)
    use eligible <- decode.field(5, decode.bool)
    decode.success(RecheckRow(
      progress_step:,
      warned:,
      stall_recoveries:,
      local_unknown:,
      since:,
      eligible:,
    ))
  }

  "-- Read a fresh snapshot after the session and turn locks, including the clock.
select progress_step, warned_at is not null as warned, stall_recoveries, local_unknown,
       progress_at::text as since,
       (progress_at + make_interval(secs => $1::int) <= statement_timestamp()
        and (protected_until is null or protected_until <= statement_timestamp())
        and (local_until is null or local_until <= statement_timestamp())
        and not exists (
          select 1 from sessions.turn_dispatch d
          where d.turn_id = t.turn_id and d.claim_number = t.claim_number
            and d.deadline > statement_timestamp()
        )
        and (warned_at is null or warned_at + make_interval(secs => $2::int) <= statement_timestamp())) as eligible
from sessions.turn t
where turn_id = $3 and claim_number = $4 and state = 'running' and stop_requested_at is null and waiting_until is null
  and lease_expires_at > clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.int(claim_number))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `warn` query
/// defined in `./src/sessions/turn_progress/sql/warn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WarnRow {
  WarnRow(turn_id: String)
}

/// Runs the `warn` query
/// defined in `./src/sessions/turn_progress/sql/warn.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn warn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(WarnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(WarnRow(turn_id:))
  }

  "update sessions.turn set warned_at = clock_timestamp()
where turn_id = $1 and lease_expires_at > clock_timestamp()
returning turn_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `warning` query
/// defined in `./src/sessions/turn_progress/sql/warning.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WarningRow {
  WarningRow(progress_step: String, pause_reason: Option(String))
}

/// Runs the `warning` query
/// defined in `./src/sessions/turn_progress/sql/warning.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn warning(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(WarningRow), pog.QueryError) {
  let decoder = {
    use progress_step <- decode.field(0, decode.string)
    use pause_reason <- decode.field(1, decode.optional(decode.string))
    decode.success(WarningRow(progress_step:, pause_reason:))
  }

  "select progress_step, pause_reason from sessions.turn
where turn_id = $1 and state = 'running' and stop_requested_at is null
  and warned_at is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
