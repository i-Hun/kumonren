//// This module contains the code to run the sql queries defined in
//// `./src/sessions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `find_summary` query
/// defined in `./src/sessions/sql/find_summary.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindSummaryRow {
  FindSummaryRow(through_sequence: Int, body: String)
}

/// Runs the `find_summary` query
/// defined in `./src/sessions/sql/find_summary.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_summary(
  db: pog.Connection,
  writer_id: String,
  arg_2: String,
) -> Result(pog.Returned(FindSummaryRow), pog.QueryError) {
  let decoder = {
    use through_sequence <- decode.field(0, decode.int)
    use body <- decode.field(1, decode.string)
    decode.success(FindSummaryRow(through_sequence:, body:))
  }

  "select through_sequence, body from sessions.summary
where writer_id = $1 and request_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(writer_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Starts a waiting turn for one message.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_turn(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Starts a waiting turn for one message.
insert into sessions.turn (turn_id, session_id, message_sequence)
values ($1, $2, $3);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `latest_summary` query
/// defined in `./src/sessions/sql/latest_summary.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LatestSummaryRow {
  LatestSummaryRow(through_sequence: Int, body: String)
}

/// The active writer sees its own progress, later turns only committed work.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn latest_summary(
  db: pog.Connection,
  active_turn_id: String,
) -> Result(pog.Returned(LatestSummaryRow), pog.QueryError) {
  let decoder = {
    use through_sequence <- decode.field(0, decode.int)
    use body <- decode.field(1, decode.string)
    decode.success(LatestSummaryRow(through_sequence:, body:))
  }

  "-- The active writer sees its own progress, later turns only committed work.
select s.through_sequence, s.body
from sessions.turn active
join sessions.summary s on s.session_id = active.session_id
join sessions.turn writer on writer.turn_id = s.writer_id
where active.turn_id = $1
  and (writer.turn_id = active.turn_id or
       (writer.state = 'done' and writer.message_sequence < active.message_sequence))
order by s.through_sequence desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(active_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_exchanges` query
/// defined in `./src/sessions/sql/list_exchanges.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListExchangesRow {
  ListExchangesRow(sequence: Int, question: String, answer: String)
}

/// Only the unsummarized suffix of the working copy, never drafts or queued text.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_exchanges(
  db: pog.Connection,
  active_turn_id: String,
  arg_2: Int,
) -> Result(pog.Returned(ListExchangesRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use question <- decode.field(1, decode.string)
    use answer <- decode.field(2, decode.string)
    decode.success(ListExchangesRow(sequence:, question:, answer:))
  }

  "-- Only the unsummarized suffix of the working copy, never drafts or queued text.
select m.sequence, m.body as question, a.body as answer
from sessions.turn active
join sessions.turn previous on previous.session_id = active.session_id
join sessions.message m on m.session_id = previous.session_id and m.sequence = previous.message_sequence
join sessions.answer a on a.turn_id = previous.turn_id
where active.turn_id = $1 and previous.state = 'done'
  and m.sequence > $2 and m.sequence < active.message_sequence
order by m.sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(active_turn_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_parent` query
/// defined in `./src/sessions/sql/lock_parent.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockParentRow {
  LockParentRow(session_id: String)
}

/// A turn never changes session. Lock its parent before taking the turn lock.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_parent(
  db: pog.Connection,
  t_urn_id: String,
) -> Result(pog.Returned(LockParentRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(LockParentRow(session_id:))
  }

  "-- A turn never changes session. Lock its parent before taking the turn lock.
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

/// A row you get from running the `lock_turn` query
/// defined in `./src/sessions/sql/lock_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockTurnRow {
  LockTurnRow(turn_id: String)
}

/// Locks the turn row until commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(LockTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(LockTurnRow(turn_id:))
  }

  "-- Locks the turn row until commit.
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

/// A row you get from running the `mark_stopped` query
/// defined in `./src/sessions/sql/mark_stopped.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MarkStoppedRow {
  MarkStoppedRow(session_id: String)
}

/// Marks the turn stopped and keeps the time of the first request to stop.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_stopped(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(MarkStoppedRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(MarkStoppedRow(session_id:))
  }

  "-- Marks the turn stopped and keeps the time of the first request to stop.
update sessions.turn
set
  state = 'stopped',
  stop_requested_at = coalesce(stop_requested_at, clock_timestamp()),
  finished_at = clock_timestamp()
where turn_id = $1
returning session_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `next_message` query
/// defined in `./src/sessions/sql/next_message.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NextMessageRow {
  NextMessageRow(sequence: Int)
}

/// The caller holds the session lock. A running turn includes a pending stop.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn next_message(
  db: pog.Connection,
  m_session_id: String,
) -> Result(pog.Returned(NextMessageRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    decode.success(NextMessageRow(sequence:))
  }

  "-- The caller holds the session lock. A running turn includes a pending stop.
select m.sequence
from sessions.message m
where m.session_id = $1 and m.delivery = 'next'
  and not exists (
    select 1 from sessions.turn active
    where active.session_id = m.session_id and active.state = 'running'
  )
  and not exists (
    select 1 from sessions.turn opened
    where opened.session_id = m.session_id and opened.message_sequence = m.sequence
  )
order by m.sequence
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(m_session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_turn` query
/// defined in `./src/sessions/sql/read_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadTurnRow {
  ReadTurnRow(
    turn_id: String,
    session_id: String,
    state: String,
    claim_key: Option(String),
    claim_number: Int,
    lease_live: Bool,
    stop_requested: Bool,
    failure_code: Option(String),
    question: String,
    answer: Option(String),
    private_draft: Option(String),
  )
}

/// Every fact of a turn whose row lock the caller holds. It is a statement of
/// its own: a statement that waits for the lock may read the clock and the
/// answer before the wait.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_turn(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    use state <- decode.field(2, decode.string)
    use claim_key <- decode.field(3, decode.optional(decode.string))
    use claim_number <- decode.field(4, decode.int)
    use lease_live <- decode.field(5, decode.bool)
    use stop_requested <- decode.field(6, decode.bool)
    use failure_code <- decode.field(7, decode.optional(decode.string))
    use question <- decode.field(8, decode.string)
    use answer <- decode.field(9, decode.optional(decode.string))
    use private_draft <- decode.field(10, decode.optional(decode.string))
    decode.success(ReadTurnRow(
      turn_id:,
      session_id:,
      state:,
      claim_key:,
      claim_number:,
      lease_live:,
      stop_requested:,
      failure_code:,
      question:,
      answer:,
      private_draft:,
    ))
  }

  "-- Every fact of a turn whose row lock the caller holds. It is a statement of
-- its own: a statement that waits for the lock may read the clock and the
-- answer before the wait.
select
  t.turn_id,
  t.session_id,
  t.state,
  t.claim_key,
  t.claim_number,
  coalesce(t.lease_expires_at > clock_timestamp(), false) as lease_live,
  t.stop_requested_at is not null as stop_requested,
  t.failure_code,
  m.body as question,
  a.body as answer,
  a.private_draft
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
left join sessions.answer a on a.turn_id = t.turn_id
where t.turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `save_summary` query
/// defined in `./src/sessions/sql/save_summary.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SaveSummaryRow {
  SaveSummaryRow(through_sequence: Int)
}

/// The caller holds the session and its live claim. Never cut at a queued,
/// unfinished, failed, stopped or foreign message.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_summary(
  db: pog.Connection,
  active_turn_id: String,
  arg_2: String,
  previous_message_sequence: Int,
  arg_4: String,
) -> Result(pog.Returned(SaveSummaryRow), pog.QueryError) {
  let decoder = {
    use through_sequence <- decode.field(0, decode.int)
    decode.success(SaveSummaryRow(through_sequence:))
  }

  "-- The caller holds the session and its live claim. Never cut at a queued,
-- unfinished, failed, stopped or foreign message.
insert into sessions.summary (writer_id, request_key, through_sequence, body, session_id)
select active.turn_id, $2, previous.message_sequence, $4, active.session_id
from sessions.turn active
join sessions.turn previous on previous.session_id = active.session_id
where active.turn_id = $1 and active.state = 'running' and active.stop_requested_at is null
  and previous.message_sequence = $3 and previous.state = 'done'
  and previous.message_sequence < active.message_sequence
returning through_sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(active_turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(previous_message_sequence))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
