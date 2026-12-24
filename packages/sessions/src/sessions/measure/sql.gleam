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
    done: Int,
    failed: Int,
    stopped: Int,
    queue_age_seconds: Int,
  )
}

/// Turns by what happens to them now. A turn is queued when no engine holds it
/// and one may take it; its age counts from the moment it became free.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn turn_load(
  db: pog.Connection,
) -> Result(pog.Returned(TurnLoadRow), pog.QueryError) {
  let decoder = {
    use queued <- decode.field(0, decode.int)
    use claimed <- decode.field(1, decode.int)
    use waiting <- decode.field(2, decode.int)
    use done <- decode.field(3, decode.int)
    use failed <- decode.field(4, decode.int)
    use stopped <- decode.field(5, decode.int)
    use queue_age_seconds <- decode.field(6, decode.int)
    decode.success(TurnLoadRow(
      queued:,
      claimed:,
      waiting:,
      done:,
      failed:,
      stopped:,
      queue_age_seconds:,
    ))
  }

  "-- Turns by what happens to them now. A turn is queued when no engine holds it
-- and one may take it; its age counts from the moment it became free.
with turns as (
  select
    case
      when state <> 'running' then state
      when waiting_until > clock_timestamp() then 'waiting'
      when stop_requested_at is null
        and (claim_key is null or lease_expires_at <= clock_timestamp())
        then 'queued'
      else 'claimed'
    end as phase,
    greatest(created_at, lease_expires_at, waiting_until) as free_since
  from sessions.turn
)
select
  count(*) filter (where phase = 'queued') as queued,
  count(*) filter (where phase = 'claimed') as claimed,
  count(*) filter (where phase = 'waiting') as waiting,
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
  |> pog.returning(decoder)
  |> pog.execute(db)
}
