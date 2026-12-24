//// This module contains the code to run the sql queries defined in
//// `./src/sessions/measure/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `reachable` query
/// defined in `./src/sessions/measure/sql/reachable.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReachableRow {
  ReachableRow(has_turns: Bool)
}

/// Fails without a database or without the tables of sessions.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn reachable(
  db: pog.Connection,
) -> Result(pog.Returned(ReachableRow), pog.QueryError) {
  let decoder = {
    use has_turns <- decode.field(0, decode.bool)
    decode.success(ReachableRow(has_turns:))
  }

  "-- Fails without a database or without the tables of sessions.
select exists (select 1 from sessions.turn) as has_turns;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `turn_load` query
/// defined in `./src/sessions/measure/sql/turn_load.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TurnLoadRow {
  TurnLoadRow(
    queued: Int,
    claimed: Int,
    waiting: Int,
    blocked: Int,
    done: Int,
    failed: Int,
    stopped: Int,
    queue_age_seconds: Int,
  )
}

/// Turns by what happens to them now: the running ones and those that ended in
/// the last 15 minutes, so the history is not read. A turn is queued when no
/// engine holds it and one may take it; its age counts from the moment it became
/// free. A free turn that no engine may take is blocked: the rules are those of
/// claim_turn/sql/take_waiting_turn.sql. Without sandboxes $1 is false.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn turn_load(
  db: pog.Connection,
  arg_1: Bool,
) -> Result(pog.Returned(TurnLoadRow), pog.QueryError) {
  let decoder = {
    use queued <- decode.field(0, decode.int)
    use claimed <- decode.field(1, decode.int)
    use waiting <- decode.field(2, decode.int)
    use blocked <- decode.field(3, decode.int)
    use done <- decode.field(4, decode.int)
    use failed <- decode.field(5, decode.int)
    use stopped <- decode.field(6, decode.int)
    use queue_age_seconds <- decode.field(7, decode.int)
    decode.success(TurnLoadRow(
      queued:,
      claimed:,
      waiting:,
      blocked:,
      done:,
      failed:,
      stopped:,
      queue_age_seconds:,
    ))
  }

  "-- Turns by what happens to them now: the running ones and those that ended in
-- the last 15 minutes, so the history is not read. A turn is queued when no
-- engine holds it and one may take it; its age counts from the moment it became
-- free. A free turn that no engine may take is blocked: the rules are those of
-- claim_turn/sql/take_waiting_turn.sql. Without sandboxes $1 is false.
with turns as (
  select
    case
      when t.waiting_until > clock_timestamp() then 'waiting'
      when t.stop_requested_at is not null
        or (t.claim_key is not null and t.lease_expires_at > clock_timestamp())
        then 'claimed'
      -- A turn that began in a sandbox needs sandboxes.
      when ($1::bool or t.sandbox_name = ''
          or (t.sandbox_name is null and t.claim_key is null))
        and (not $1::bool or t.sandbox_name = '' or not exists (
          select 1 from sessions.sandbox_operation pending
          where pending.sandbox_name = coalesce(t.sandbox_name, s.sandbox_name)
            and pending.finished_at is null
            and pending.turn_id <> t.turn_id
        ))
        and (not $1::bool or t.sandbox_name = '' or not exists (
          select 1 from sessions.turn busy
          where busy.state = 'running' and busy.turn_id <> t.turn_id
            and (busy.sandbox_name = coalesce(t.sandbox_name, s.sandbox_name)
              or (coalesce(t.sandbox_name, s.sandbox_name) = 'local'
                and busy.sandbox_name is null and busy.claim_key is not null
                and busy.waiting_until is null
                and (t.claim_key is null
                  or busy.lease_expires_at > clock_timestamp())))
        ))
        then 'queued'
      else 'blocked'
    end as phase,
    greatest(t.created_at, t.lease_expires_at, t.waiting_until) as free_since
  from sessions.turn t
  join sessions.session s on s.session_id = t.session_id
  where t.state = 'running'
  union all
  -- now() and not clock_timestamp(): only a stable time can use the index.
  select state as phase, null as free_since
  from sessions.turn
  where finished_at > now() - interval '15 minutes'
)
select
  count(*) filter (where phase = 'queued') as queued,
  count(*) filter (where phase = 'claimed') as claimed,
  count(*) filter (where phase = 'waiting') as waiting,
  count(*) filter (where phase = 'blocked') as blocked,
  count(*) filter (where phase = 'done') as done,
  count(*) filter (where phase = 'failed') as failed,
  count(*) filter (where phase = 'stopped') as stopped,
  coalesce(
    floor(extract(epoch from clock_timestamp()
      - min(free_since) filter (where phase = 'queued'))),
    0
  )::bigint as queue_age_seconds
from turns;
"
  |> pog.query
  |> pog.parameter(pog.bool(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
