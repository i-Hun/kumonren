//// This module contains the code to run the sql queries defined in
//// `./src/sessions/accept_message/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Moves the session to its newest message.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn advance_session(
  db: pog.Connection,
  arg_1: String,
  last_sequence: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Moves the session to its newest message.
update sessions.session
set last_sequence = $2
where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(last_sequence))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_message` query
/// defined in `./src/sessions/accept_message/sql/find_message.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindMessageRow {
  FindMessageRow(sequence: Int, body: String)
}

/// The message stored earlier under this request key, if any.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_message(
  db: pog.Connection,
  session_id: String,
  arg_2: String,
) -> Result(pog.Returned(FindMessageRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use body <- decode.field(1, decode.string)
    decode.success(FindMessageRow(sequence:, body:))
  }

  "-- The message stored earlier under this request key, if any.
select sequence, body
from sessions.message
where session_id = $1 and request_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The parent is already locked. A stopping turn keeps the slot but cannot
/// accept more corrections, and neither does one that waits for a person: the
/// message is the next one. A caller may also always queue independent input.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_message(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
  arg_4: String,
  arg_5: Bool,
  arg_6: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The parent is already locked. A stopping turn keeps the slot but cannot
-- accept more corrections, and neither does one that waits for a person: the
-- message is the next one. A caller may also always queue independent input.
insert into sessions.message (session_id, sequence, request_key, body, automated, delivery, target_turn_id)
select s.session_id, $2, $3, $4, $5,
       case when active.turn_id is null then 'next' else 'current' end, active.turn_id
from sessions.session s
left join lateral (
  select t.turn_id from sessions.turn t
  where not $6::boolean and t.session_id = s.session_id
    and t.state = 'running' and t.stop_requested_at is null
    and t.waiting_until is null
  for update
) active on true
where s.session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.bool(arg_5))
  |> pog.parameter(pog.bool(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_session` query
/// defined in `./src/sessions/accept_message/sql/lock_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockSessionRow {
  LockSessionRow(last_sequence: Int)
}

/// Creates the session on its first message and locks its row until commit. A
/// later message does not change the sandbox of the session.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_session(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(LockSessionRow), pog.QueryError) {
  let decoder = {
    use last_sequence <- decode.field(0, decode.int)
    decode.success(LockSessionRow(last_sequence:))
  }

  "-- Creates the session on its first message and locks its row until commit. A
-- later message does not change the sandbox of the session.
insert into sessions.session (session_id, sandbox_name)
values ($1, $2)
on conflict (session_id) do update set session_id = excluded.session_id
returning last_sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `missing_executor_result` query
/// defined in `./src/sessions/accept_message/sql/missing_executor_result.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MissingExecutorResultRow {
  MissingExecutorResultRow(session_id: String)
}

/// A pre-upgrade part has no reserved id. Only its automated opening counts.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn missing_executor_result(
  db: pog.Connection,
  m_target_turn_id: String,
  arg_2: List(String),
  arg_3: List(String),
  arg_4: List(Bool),
  arg_5: List(String),
) -> Result(pog.Returned(MissingExecutorResultRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(MissingExecutorResultRow(session_id:))
  }

  "-- A pre-upgrade part has no reserved id. Only its automated opening counts.
select p.session_id
from unnest($2::text[], $3::text[], $4::boolean[], $5::text[])
  as p(session_id, request_key, expired, attempt)
where (p.expired or exists (
  select 1 from sessions.turn t
  join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
  where t.session_id = p.session_id and m.automated and t.state <> 'running'
    and (t.turn_id = p.attempt or (p.attempt = '' and t.message_sequence = 1))
)) and not exists (
  select 1 from sessions.message m
  where m.target_turn_id = $1 and m.turn_only and m.request_key = p.request_key
)
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(m_target_turn_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.bool(value) }, arg_4))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `notify_executor` query
/// defined in `./src/sessions/accept_message/sql/notify_executor.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NotifyExecutorRow {
  NotifyExecutorRow(accepted: Bool)
}

/// The caller holds the target session. A completion can reach a waiting lead,
/// but a peer message requires both claims to be live at this append. Peer
/// callers already hold both sessions and both turns in their transaction.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn notify_executor(
  db: pog.Connection,
  session_id: String,
  turn_id: String,
  request_key: String,
  body: String,
  sender_turn_id: String,
  sender_claim_number: Int,
) -> Result(pog.Returned(NotifyExecutorRow), pog.QueryError) {
  let decoder = {
    use accepted <- decode.field(0, decode.bool)
    decode.success(NotifyExecutorRow(accepted:))
  }

  "-- The caller holds the target session. A completion can reach a waiting lead,
-- but a peer message requires both claims to be live at this append. Peer
-- callers already hold both sessions and both turns in their transaction.
with lead as materialized (
  select turn_id, lease_expires_at from sessions.turn
  where session_id = $1 and turn_id = $2 and state = 'running'
    and stop_requested_at is null
  for update
), stamped as materialized (
  select lead.*, clock_timestamp() as checked_at from lead
), target as (
  select stamped.turn_id from stamped
  where $5::text = '' or (
    stamped.lease_expires_at > stamped.checked_at
    and exists (
      select 1 from sessions.turn sender
      where sender.turn_id = $5 and sender.claim_number = $6
        and sender.state = 'running' and sender.stop_requested_at is null
        and sender.lease_expires_at > stamped.checked_at
    )
  )
), added as (
  insert into sessions.message
    (session_id, sequence, request_key, body, automated, delivery, target_turn_id, turn_only)
  select s.session_id, s.last_sequence + 1, $3, $4, true, 'current', target.turn_id, true
  from sessions.session s cross join target
  where s.session_id = $1
  on conflict (session_id, request_key) do nothing
  returning sequence
), advanced as (
  update sessions.session set last_sequence = added.sequence
  from added where session_id = $1
  returning last_sequence
)
select exists (select 1 from advanced) or exists (
  select 1 from sessions.message
  where session_id = $1 and request_key = $3 and body = $4
    and turn_only and target_turn_id = $2
) as accepted
from target;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(request_key))
  |> pog.parameter(pog.text(body))
  |> pog.parameter(pog.text(sender_turn_id))
  |> pog.parameter(pog.int(sender_claim_number))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
