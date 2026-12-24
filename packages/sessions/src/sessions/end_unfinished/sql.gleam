//// This module contains the code to run the sql queries defined in
//// `./src/sessions/end_unfinished/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Expire the lease and keep its fence, as a release does.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_claim(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Expire the lease and keep its fence, as a release does.
update sessions.turn
set
  -- A turn that was never claimed has no lease.
  lease_expires_at = case when claim_key is not null
    then least(lease_expires_at, clock_timestamp()) end,
  waiting_until = null
where turn_id = $1 and state = 'running';
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `fail_restored` query
/// defined in `./src/sessions/end_unfinished/sql/fail_restored.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FailRestoredRow {
  FailRestoredRow(session_id: String)
}

/// A turn that nobody asked to stop fails. The caller holds both locks.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn fail_restored(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(FailRestoredRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(FailRestoredRow(session_id:))
  }

  "-- A turn that nobody asked to stop fails. The caller holds both locks.
update sessions.turn
set state = 'failed', failure_code = 'restored', finished_at = clock_timestamp()
where turn_id = $1 and state = 'running' and stop_requested_at is null
returning session_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_queue` query
/// defined in `./src/sessions/end_unfinished/sql/lock_queue.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockQueueRow {
  LockQueueRow(session_id: String)
}

/// Runs the `lock_queue` query
/// defined in `./src/sessions/end_unfinished/sql/lock_queue.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_queue(
  db: pog.Connection,
  session_id: String,
) -> Result(pog.Returned(LockQueueRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(LockQueueRow(session_id:))
  }

  "select session_id from sessions.session where session_id = $1 for update;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `running_turn` query
/// defined in `./src/sessions/end_unfinished/sql/running_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RunningTurnRow {
  RunningTurnRow(turn_id: String)
}

/// One turn that has not ended.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn running_turn(
  db: pog.Connection,
) -> Result(pog.Returned(RunningTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(RunningTurnRow(turn_id:))
  }

  "-- One turn that has not ended.
select turn_id
from sessions.turn
where state = 'running'
order by created_at, turn_id
limit 1;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `still_running` query
/// defined in `./src/sessions/end_unfinished/sql/still_running.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type StillRunningRow {
  StillRunningRow(turn_id: String)
}

/// Runs the `still_running` query
/// defined in `./src/sessions/end_unfinished/sql/still_running.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn still_running(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(StillRunningRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(StillRunningRow(turn_id:))
  }

  "select turn_id from sessions.turn where turn_id = $1 and state = 'running';
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting_session` query
/// defined in `./src/sessions/end_unfinished/sql/waiting_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingSessionRow {
  WaitingSessionRow(session_id: String)
}

/// A session with a queued message and no turn that runs.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_session(
  db: pog.Connection,
) -> Result(pog.Returned(WaitingSessionRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(WaitingSessionRow(session_id:))
  }

  "-- A session with a queued message and no turn that runs.
select m.session_id
from sessions.message m
where m.delivery = 'next'
  and not exists (
    select 1 from sessions.turn active
    where active.session_id = m.session_id and active.state = 'running'
  )
  and not exists (
    select 1 from sessions.turn opened
    where opened.session_id = m.session_id and opened.message_sequence = m.sequence
  )
limit 1;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
