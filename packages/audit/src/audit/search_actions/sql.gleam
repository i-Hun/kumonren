//// This module contains the code to run the sql queries defined in
//// `./src/audit/search_actions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `find_actions` query
/// defined in `./src/audit/search_actions/sql/find_actions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindActionsRow {
  FindActionsRow(
    id: Int,
    actor: String,
    on_behalf_of: String,
    name: String,
    target: String,
    outcome: String,
    facts: String,
    created_at: Timestamp,
  )
}

/// The newest entries first. An empty text filters nothing. The times are in
/// seconds since 1970, because squirrel has no timestamptz.
/// An entry is of a team by its target or its fact `board` or `team`, or else by
/// the conversations of the team: the targets given for them, and their turns.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_actions(
  db: pog.Connection,
  arg_1: Int,
  arg_2: String,
  arg_3: String,
  arg_4: Float,
  arg_5: Float,
  target: String,
  arg_7: List(String),
  arg_8: List(String),
  arg_9: Int,
) -> Result(pog.Returned(FindActionsRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    use actor <- decode.field(1, decode.string)
    use on_behalf_of <- decode.field(2, decode.string)
    use name <- decode.field(3, decode.string)
    use target <- decode.field(4, decode.string)
    use outcome <- decode.field(5, decode.string)
    use facts <- decode.field(6, decode.string)
    use created_at <- decode.field(7, pog.timestamp_decoder())
    decode.success(FindActionsRow(
      id:,
      actor:,
      on_behalf_of:,
      name:,
      target:,
      outcome:,
      facts:,
      created_at:,
    ))
  }

  "-- The newest entries first. An empty text filters nothing. The times are in
-- seconds since 1970, because squirrel has no timestamptz.
-- An entry is of a team by its target or its fact `board` or `team`, or else by
-- the conversations of the team: the targets given for them, and their turns.
with turns as (
  select turn_id
  from audit.event
  where kind = 'turn.opened' and facts ->> 'session_id' = any($8::text[])
)
select
  id,
  actor,
  coalesce(on_behalf_of, '') as on_behalf_of,
  name,
  target,
  outcome,
  facts,
  created_at at time zone 'utc' as created_at
from audit.action
where id < $1
  and ($2 = '' or actor = 'person/' || $2 or on_behalf_of = $2)
  and ($3 = '' or name = $3)
  and created_at >= to_timestamp($4)
  and created_at < to_timestamp($5)
  and (
    $6 = ''
    or target = $6
    or facts ->> 'board' = $6
    or facts ->> 'team' = $6
    or target = any($7::text[])
    or target in (select 'turn/' || turn_id from turns)
    or facts ->> 'turn_id' in (select turn_id from turns)
  )
order by id desc
limit $9;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.float(arg_4))
  |> pog.parameter(pog.float(arg_5))
  |> pog.parameter(pog.text(target))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_7))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_8))
  |> pog.parameter(pog.int(arg_9))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `limit_wait` query
/// defined in `./src/audit/search_actions/sql/limit_wait.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LimitWaitRow {
  LimitWaitRow(lock_timeout: String)
}

/// For this transaction only.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn limit_wait(
  db: pog.Connection,
) -> Result(pog.Returned(LimitWaitRow), pog.QueryError) {
  let decoder = {
    use lock_timeout <- decode.field(0, decode.string)
    decode.success(LimitWaitRow(lock_timeout:))
  }

  "-- For this transaction only.
select set_config('lock_timeout', '2s', true) as lock_timeout;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_log` query
/// defined in `./src/audit/search_actions/sql/lock_log.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockLogRow {
  LockLogRow(locked: Int)
}

/// Waits for every transaction that has written an entry and not ended. New ones
/// wait behind this one, so it gives up soon.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_log(
  db: pog.Connection,
) -> Result(pog.Returned(LockLogRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.int)
    decode.success(LockLogRow(locked:))
  }

  "-- Waits for every transaction that has written an entry and not ended. New ones
-- wait behind this one, so it gives up soon.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('audit.action', 0));
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Ends the lease. The position never goes back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn move_position(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Ends the lease. The position never goes back.
update audit.forwarding
set sent = greatest(sent, $1), next_at = now()
where only_row;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `newest_action` query
/// defined in `./src/audit/search_actions/sql/newest_action.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NewestActionRow {
  NewestActionRow(id: Int)
}

/// Runs the `newest_action` query
/// defined in `./src/audit/search_actions/sql/newest_action.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn newest_action(
  db: pog.Connection,
) -> Result(pog.Returned(NewestActionRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    decode.success(NewestActionRow(id:))
  }

  "select coalesce(max(id), 0) as id
from audit.action;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_position` query
/// defined in `./src/audit/search_actions/sql/take_position.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakePositionRow {
  TakePositionRow(sent: Int)
}

/// Leases the position for a minute. No row: another hub has it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_position(
  db: pog.Connection,
) -> Result(pog.Returned(TakePositionRow), pog.QueryError) {
  let decoder = {
    use sent <- decode.field(0, decode.int)
    decode.success(TakePositionRow(sent:))
  }

  "-- Leases the position for a minute. No row: another hub has it.
update audit.forwarding
set next_at = now() + interval '1 minute'
where only_row and next_at <= now()
returning sent;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
