//// This module contains the code to run the sql queries defined in
//// `./src/sessions/renew_claim/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The turn is free from the answer on, or from the deadline if that passed
/// first, so the time it waited does not count as time in the queue.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn clear_waiting(
  db: pog.Connection,
  turn_id: String,
  arg_2: Bool,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The turn is free from the answer on, or from the deadline if that passed
-- first, so the time it waited does not count as time in the queue.
update sessions.turn
set waiting_until = null,
  lease_expires_at = case
    when claim_key is not null and waiting_until is not null
    then greatest(lease_expires_at, least(waiting_until, clock_timestamp()))
    else lease_expires_at
  end
where turn_id = $1 and waiting_until is not null and pause_reason is null
  and ($2::boolean or waiting_until = nullif($3::text, '')::timestamptz);
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.bool(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Moves the end of the lease forward, never back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn extend_lease(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Moves the end of the lease forward, never back.
update sessions.turn
set lease_expires_at = greatest(
  lease_expires_at,
  clock_timestamp() + make_interval(secs => $2::int)
)
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `release_lease` query
/// defined in `./src/sessions/renew_claim/sql/release_lease.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReleaseLeaseRow {
  ReleaseLeaseRow(turn_id: String)
}

/// Expire the lease without clearing its fence, sandbox binding or request key.
/// Stop, renewal and takeover all use the same session and turn locks.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn release_lease(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ReleaseLeaseRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(ReleaseLeaseRow(turn_id:))
  }

  "-- Expire the lease without clearing its fence, sandbox binding or request key.
-- Stop, renewal and takeover all use the same session and turn locks.
update sessions.turn
set lease_expires_at = clock_timestamp()
where turn_id = $1 and lease_expires_at > clock_timestamp()
returning turn_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `renew_live` query
/// defined in `./src/sessions/renew_claim/sql/renew_live.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RenewLiveRow {
  RenewLiveRow(turn_id: String)
}

/// The usual renewal: a live claim answers with its turn, in one statement. No
/// row says only that this was not the usual case.
///
/// A lease that was moved less than a tenth of $3 seconds ago is not locked and
/// not written, only read: a write for every request of an engine would leave a
/// dead row each time. So a lease may be shorter than asked by that tenth, never
/// by more.
///
/// An older one is locked first, and only then compared with the clock: a holder
/// that only locked the row left it as it was, so PostgreSQL would not evaluate a
/// condition of the update again, and a lease that ended during the wait would
/// be moved. `materialized` must stay, as in `lock_claim`.
///
/// It takes the lock of the turn without the one of the session. It is part of no
/// deadlock only because it runs in a transaction of its own: it waits for one
/// lock, holds nothing meanwhile and gives the lock back at its end. It changes
/// only the end of the lease, which no decision about a session takes from it
/// without the lock of the turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn renew_live(
  db: pog.Connection,
  turn_id: String,
  claim_number: Int,
  arg_3: Int,
) -> Result(pog.Returned(RenewLiveRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(RenewLiveRow(turn_id:))
  }

  "-- The usual renewal: a live claim answers with its turn, in one statement. No
-- row says only that this was not the usual case.
--
-- A lease that was moved less than a tenth of $3 seconds ago is not locked and
-- not written, only read: a write for every request of an engine would leave a
-- dead row each time. So a lease may be shorter than asked by that tenth, never
-- by more.
--
-- An older one is locked first, and only then compared with the clock: a holder
-- that only locked the row left it as it was, so PostgreSQL would not evaluate a
-- condition of the update again, and a lease that ended during the wait would
-- be moved. `materialized` must stay, as in `lock_claim`.
--
-- It takes the lock of the turn without the one of the session. It is part of no
-- deadlock only because it runs in a transaction of its own: it waits for one
-- lock, holds nothing meanwhile and gives the lock back at its end. It changes
-- only the end of the lease, which no decision about a session takes from it
-- without the lock of the turn.
with locked as materialized (
  select lease_expires_at
  from sessions.turn
  where turn_id = $1 and claim_number = $2
    and state = 'running' and stop_requested_at is null
    and lease_expires_at < clock_timestamp() + make_interval(secs => $3::int * 0.9)
  for update
),

moved as (
  update sessions.turn
  set lease_expires_at = greatest(
    lease_expires_at,
    clock_timestamp() + make_interval(secs => $3::int)
  )
  where turn_id = $1
    and exists (
      select 1 from locked where lease_expires_at > clock_timestamp()
    )
  returning turn_id
)

select turn_id from moved
union all
select turn_id from sessions.turn
where turn_id = $1 and claim_number = $2
  and state = 'running' and stop_requested_at is null
  and lease_expires_at >= clock_timestamp() + make_interval(secs => $3::int * 0.9);
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.int(claim_number))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The caller holds the turn lock. The time is RFC 3339. A turn that waits
/// gives up its sandbox, so the other conversations of the person go on; the
/// next claim binds it again. The empty name stays: that turn uses none. A
/// sandbox of this turn alone stays too, with its files.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_waiting(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The caller holds the turn lock. The time is RFC 3339. A turn that waits
-- gives up its sandbox, so the other conversations of the person go on; the
-- next claim binds it again. The empty name stays: that turn uses none. A
-- sandbox of this turn alone stays too, with its files.
update sessions.turn
set waiting_until = $2::text::timestamptz,
  warned_at = null, protected_until = null, local_until = null, progress_step = 'continuing',
  sandbox_name = case
    when sandbox_name = '' or sandbox_name = sessions.turn_sandbox(turn_id)
    then sandbox_name
  end
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
