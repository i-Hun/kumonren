//// This module contains the code to run the sql queries defined in
//// `./src/sessions/stop_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// Never withdraw an opening or a correction already in the journal.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn cancel_unread(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Never withdraw an opening or a correction already in the journal.
update sessions.message m
set delivery = 'cancelled', target_turn_id = null, offered = false
where m.session_id = any($1::text[]) and m.delivery in ('current', 'next')
  and m.journal_key is null and not exists (
    select 1 from sessions.turn t
    where t.session_id = m.session_id and t.message_sequence = m.sequence
  );
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_conversations` query
/// defined in `./src/sessions/stop_turn/sql/lock_conversations.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockConversationsRow {
  LockConversationsRow(session_id: String)
}

/// Claims, completions, and Stop all lock the parent before the turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_conversations(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(LockConversationsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(LockConversationsRow(session_id:))
  }

  "-- Claims, completions, and Stop all lock the parent before the turn.
select s.session_id from sessions.session s
where s.session_id = any($1::text[])
order by s.session_id for update;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pending` query
/// defined in `./src/sessions/stop_turn/sql/pending.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PendingRow {
  PendingRow(turn_id: String)
}

/// Runs the `pending` query
/// defined in `./src/sessions/stop_turn/sql/pending.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pending(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(PendingRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(PendingRow(turn_id:))
  }

  "select turn_id from sessions.turn
where turn_id = any($1::text[]) and state = 'running' and stop_requested_at is not null;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `request_stop` query
/// defined in `./src/sessions/stop_turn/sql/request_stop.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RequestStopRow {
  RequestStopRow(turn_id: String)
}

/// Stores the wish to stop for the engine that holds the turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn request_stop(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: Int,
) -> Result(pog.Returned(RequestStopRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(RequestStopRow(turn_id:))
  }

  "-- Stores the wish to stop for the engine that holds the turn.
update sessions.turn
-- Keep the sandbox through the 30-second silence window even if the
-- engine learned of Stop at the very end of its lease. No work can renew
-- this deadline. Admitted operations keep their own fence after confirmation.
set stop_requested_at = clock_timestamp(),
    lease_expires_at = case
      when sandbox_name <> '' and lease_expires_at > clock_timestamp()
      then lease_expires_at + make_interval(secs => $2::int)
      else lease_expires_at end
where turn_id = any($1::text[]) and stop_requested_at is null
returning turn_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `running` query
/// defined in `./src/sessions/stop_turn/sql/running.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RunningRow {
  RunningRow(session_id: String, turn_id: String, opened: Timestamp)
}

/// Runs the `running` query
/// defined in `./src/sessions/stop_turn/sql/running.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn running(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(RunningRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use turn_id <- decode.field(1, decode.string)
    use opened <- decode.field(2, pog.timestamp_decoder())
    decode.success(RunningRow(session_id:, turn_id:, opened:))
  }

  "select session_id, turn_id, created_at at time zone 'utc' as opened
from sessions.turn where session_id = any($1::text[]) and state = 'running'
for update;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
