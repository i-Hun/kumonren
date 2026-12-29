//// This module contains the code to run the sql queries defined in
//// `./test/sessions/lock_holder/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Allows the parent lookup (ACCESS SHARE on turn), but not a fresh
/// SELECT FOR UPDATE on turn (ROW SHARE), even for a missing id.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn block_turn_writes(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Allows the parent lookup (ACCESS SHARE on turn), but not a fresh
-- SELECT FOR UPDATE on turn (ROW SHARE), even for a missing id.
lock table sessions.turn in exclusive mode;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `clear_activity_snapshot` query
/// defined in `./test/sessions/lock_holder/sql/clear_activity_snapshot.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ClearActivitySnapshotRow {
  ClearActivitySnapshotRow(cleared: String)
}

/// Runs the `clear_activity_snapshot` query
/// defined in `./test/sessions/lock_holder/sql/clear_activity_snapshot.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn clear_activity_snapshot(
  db: pog.Connection,
) -> Result(pog.Returned(ClearActivitySnapshotRow), pog.QueryError) {
  let decoder = {
    use cleared <- decode.field(0, decode.string)
    decode.success(ClearActivitySnapshotRow(cleared:))
  }

  "select pg_stat_clear_snapshot()::text as cleared;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `free_session` query
/// defined in `./test/sessions/lock_holder/sql/free_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FreeSessionRow {
  FreeSessionRow(session_id: String)
}

/// The session of a turn when nobody has its row lock, otherwise nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn free_session(
  db: pog.Connection,
  t_urn_id: String,
) -> Result(pog.Returned(FreeSessionRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(FreeSessionRow(session_id:))
  }

  "-- The session of a turn when nobody has its row lock, otherwise nothing.
select s.session_id
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
where t.turn_id = $1
for update of s skip locked;
"
  |> pog.query
  |> pog.parameter(pog.text(t_urn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `free_turn` query
/// defined in `./test/sessions/lock_holder/sql/free_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FreeTurnRow {
  FreeTurnRow(turn_id: String)
}

/// The turn when nobody has its row lock, otherwise nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn free_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(FreeTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(FreeTurnRow(turn_id:))
  }

  "-- The turn when nobody has its row lock, otherwise nothing.
select turn_id
from sessions.turn
where turn_id = $1
for update skip locked;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_session` query
/// defined in `./test/sessions/lock_holder/sql/hold_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldSessionRow {
  HoldSessionRow(session_id: String)
}

/// Holds the row lock of the session of a turn and leaves the turn free.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_session(
  db: pog.Connection,
  t_urn_id: String,
) -> Result(pog.Returned(HoldSessionRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(HoldSessionRow(session_id:))
  }

  "-- Holds the row lock of the session of a turn and leaves the turn free.
select s.session_id
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
where t.turn_id = $1
for update of s;
"
  |> pog.query
  |> pog.parameter(pog.text(t_urn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_turn` query
/// defined in `./test/sessions/lock_holder/sql/hold_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldTurnRow {
  HoldTurnRow(turn_id: String)
}

/// Holds the row lock of a turn, so that a request of another engine waits.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(HoldTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(HoldTurnRow(turn_id:))
  }

  "-- Holds the row lock of a turn, so that a request of another engine waits.
select turn_id
from sessions.turn
where turn_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_lease` query
/// defined in `./test/sessions/lock_holder/sql/read_lease.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadLeaseRow {
  ReadLeaseRow(milliseconds: Int, version: String)
}

/// How long the lease still lasts, and which version of the row says so.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_lease(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ReadLeaseRow), pog.QueryError) {
  let decoder = {
    use milliseconds <- decode.field(0, decode.int)
    use version <- decode.field(1, decode.string)
    decode.success(ReadLeaseRow(milliseconds:, version:))
  }

  "-- How long the lease still lasts, and which version of the row says so.
select
  floor(extract(epoch from lease_expires_at - clock_timestamp()) * 1000)::bigint
    as milliseconds,
  ctid::text as version
from sessions.turn
where turn_id = $1 and lease_expires_at is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting_behind` query
/// defined in `./test/sessions/lock_holder/sql/waiting_behind.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingBehindRow {
  WaitingBehindRow(pid: Int)
}

/// A second waiter can be blocked by the holder or by the first waiter's tuple lock.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_behind(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(WaitingBehindRow), pog.QueryError) {
  let decoder = {
    use pid <- decode.field(0, decode.int)
    decode.success(WaitingBehindRow(pid:))
  }

  "-- A second waiter can be blocked by the holder or by the first waiter's tuple lock.
select pid from pg_stat_get_activity(null)
where pid <> $1
  and pg_backend_pid() = any(pg_blocking_pids($1))
  and pg_blocking_pids(pid) && array[pg_backend_pid(), $1]
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting_on_us` query
/// defined in `./test/sessions/lock_holder/sql/waiting_on_us.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingOnUsRow {
  WaitingOnUsRow(pid: Int)
}

/// Synchronize with the claim blocked on our audit counter, not a timer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_on_us(
  db: pog.Connection,
) -> Result(pog.Returned(WaitingOnUsRow), pog.QueryError) {
  let decoder = {
    use pid <- decode.field(0, decode.int)
    decode.success(WaitingOnUsRow(pid:))
  }

  "-- Synchronize with the claim blocked on our audit counter, not a timer.
select pid from pg_stat_get_activity(null)
where pg_backend_pid() = any(pg_blocking_pids(pid))
limit 1;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
