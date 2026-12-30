//// This module contains the code to run the sql queries defined in
//// `./src/sessions/steer_task/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `active_executor` query
/// defined in `./src/sessions/steer_task/sql/active_executor.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ActiveExecutorRow {
  ActiveExecutorRow(turn_id: String)
}

/// Never charge a person's later turn to the program of an executor's lead.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn active_executor(
  db: pog.Connection,
  t_session_id: String,
  arg_2: String,
) -> Result(pog.Returned(ActiveExecutorRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(ActiveExecutorRow(turn_id:))
  }

  "-- Never charge a person's later turn to the program of an executor's lead.
select t.turn_id from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.state = 'running' and m.automated
  and (t.turn_id = $2 or ($2 = '' and t.message_sequence = 1));
"
  |> pog.query
  |> pog.parameter(pog.text(t_session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `attach` query
/// defined in `./src/sessions/steer_task/sql/attach.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AttachRow {
  AttachRow(sequence: Int)
}

/// The session is already locked. Never create a conversation or a next turn.
/// A held turn can consume this correction on wake, not before.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn attach(
  db: pog.Connection,
  session_id: String,
  turn_id: String,
  arg_3: String,
) -> Result(pog.Returned(AttachRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    decode.success(AttachRow(sequence:))
  }

  "-- The session is already locked. Never create a conversation or a next turn.
-- A held turn can consume this correction on wake, not before.
with live as (
  select session_id from sessions.turn
  where session_id = $1 and turn_id = $2 and state = 'running' and stop_requested_at is null
  for update
), advanced as (
  update sessions.session set last_sequence = last_sequence + 1
  where session_id in (select session_id from live)
  returning session_id, last_sequence
)
insert into sessions.message
  (session_id, sequence, request_key, body, automated, delivery, target_turn_id)
select session_id, last_sequence, 'task-comment/' || last_sequence::text, $3, true, 'current', $2
from advanced returning sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `consumed` query
/// defined in `./src/sessions/steer_task/sql/consumed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ConsumedRow {
  ConsumedRow(session_id: String, sequence: Int)
}

/// Runs the `consumed` query
/// defined in `./src/sessions/steer_task/sql/consumed.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn consumed(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(Int),
) -> Result(pog.Returned(ConsumedRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    decode.success(ConsumedRow(session_id:, sequence:))
  }

  "select m.session_id, m.sequence from sessions.message m
join unnest($1::text[], $2::bigint[]) as sent(session_id, sequence)
  on sent.session_id = m.session_id and sent.sequence = m.sequence
where m.journal_key is not null and m.request_key like 'task-comment/%';
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `executor_observations` query
/// defined in `./src/sessions/steer_task/sql/executor_observations.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ExecutorObservationsRow {
  ExecutorObservationsRow(
    turn_id: Option(String),
    state: Option(String),
    stop_requested: Bool,
    failure_code: Option(String),
    answer: Option(String),
    private_draft: Option(String),
    claimed: Bool,
    late: Bool,
    continued: Bool,
  )
}

/// Match the continued turn, or prove the automated board opening. Read its
/// state and timing in the same snapshot (never adopt a human follow-up).
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn executor_observations(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
  arg_3: List(String),
  arg_4: String,
) -> Result(pog.Returned(ExecutorObservationsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.optional(decode.string))
    use state <- decode.field(1, decode.optional(decode.string))
    use stop_requested <- decode.field(2, decode.bool)
    use failure_code <- decode.field(3, decode.optional(decode.string))
    use answer <- decode.field(4, decode.optional(decode.string))
    use private_draft <- decode.field(5, decode.optional(decode.string))
    use claimed <- decode.field(6, decode.bool)
    use late <- decode.field(7, decode.bool)
    use continued <- decode.field(8, decode.bool)
    decode.success(ExecutorObservationsRow(
      turn_id:,
      state:,
      stop_requested:,
      failure_code:,
      answer:,
      private_draft:,
      claimed:,
      late:,
      continued:,
    ))
  }

  "-- Match the continued turn, or prove the automated board opening. Read its
-- state and timing in the same snapshot (never adopt a human follow-up).
select t.turn_id, t.state, t.stop_requested_at is not null as stop_requested,
       t.failure_code, a.body as answer, a.private_draft,
       (t.claim_number > 0) is true as claimed,
       (t.finished_at >= $4::text::timestamptz) is true as late,
       requested.latest <> '' as continued
from unnest($1::text[], $2::text[], $3::text[]) with ordinality
  as requested(session_id, opening_key, latest, position)
left join lateral (
  select turn_id, state, stop_requested_at, failure_code, claim_number, finished_at
  from sessions.turn
  where requested.latest <> '' and turn_id = requested.latest
    and session_id = requested.session_id
  union all
  select opening.turn_id, opening.state, opening.stop_requested_at,
         opening.failure_code, opening.claim_number, opening.finished_at
  from sessions.turn opening
  where requested.latest = '' and (opening.session_id, opening.message_sequence) = (
    select m.session_id, m.sequence from sessions.message m
    where m.session_id = requested.session_id and m.sequence = 1
      and m.automated and m.request_key = requested.opening_key
  )
  limit 1
) t on true
left join sessions.answer a on a.turn_id = t.turn_id
order by requested.position;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `executor_opening` query
/// defined in `./src/sessions/steer_task/sql/executor_opening.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ExecutorOpeningRow {
  ExecutorOpeningRow(turn_id: String)
}

/// Only the automated board opening can be the initial executor, even after it ends.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn executor_opening(
  db: pog.Connection,
  t_session_id: String,
  arg_2: String,
) -> Result(pog.Returned(ExecutorOpeningRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(ExecutorOpeningRow(turn_id:))
  }

  "-- Only the automated board opening can be the initial executor, even after it ends.
select t.turn_id from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.message_sequence = 1 and m.automated and m.request_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(t_session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `executor_position` query
/// defined in `./src/sessions/steer_task/sql/executor_position.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ExecutorPositionRow {
  ExecutorPositionRow(waiting: Bool, latest: Bool, continuation: String)
}

/// A continuation must not inherit a person's later exchange. Check under the
/// session lock, before appending anything, including when the other turn ended.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn executor_position(
  db: pog.Connection,
  t_session_id: String,
  t_urn_id: String,
) -> Result(pog.Returned(ExecutorPositionRow), pog.QueryError) {
  let decoder = {
    use waiting <- decode.field(0, decode.bool)
    use latest <- decode.field(1, decode.bool)
    use continuation <- decode.field(2, decode.string)
    decode.success(ExecutorPositionRow(waiting:, latest:, continuation:))
  }

  "-- A continuation must not inherit a person's later exchange. Check under the
-- session lock, before appending anything, including when the other turn ended.
select coalesce(t.waiting_until > clock_timestamp(), false) as waiting,
  not exists (
    select 1 from sessions.turn later
    where later.session_id = t.session_id and later.message_sequence > t.message_sequence
  ) as latest,
  case when m.request_key = t.turn_id then m.body else '' end as continuation
from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.turn_id = $2 and m.automated;
"
  |> pog.query
  |> pog.parameter(pog.text(t_session_id))
  |> pog.parameter(pog.text(t_urn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_live_claim` query
/// defined in `./src/sessions/steer_task/sql/lock_live_claim.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockLiveClaimRow {
  LockLiveClaimRow(state: String)
}

/// The session is already held. Read the time after locking the exact turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_live_claim(
  db: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(pog.Returned(LockLiveClaimRow), pog.QueryError) {
  let decoder = {
    use state <- decode.field(0, decode.string)
    decode.success(LockLiveClaimRow(state:))
  }

  "-- The session is already held. Read the time after locking the exact turn.
with locked as materialized (
  select state, stop_requested_at, lease_expires_at
  from sessions.turn where session_id = $1 and turn_id = $2
  for update
)
select state from locked where state = 'running' and stop_requested_at is null
  and lease_expires_at > clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `opening` query
/// defined in `./src/sessions/steer_task/sql/opening.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpeningRow {
  OpeningRow(turn_id: String)
}

/// A person may send the same words. Only a hub opening binds a card.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn opening(
  db: pog.Connection,
  t_session_id: String,
  t_message_sequence: Int,
) -> Result(pog.Returned(OpeningRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(OpeningRow(turn_id:))
  }

  "-- A person may send the same words. Only a hub opening binds a card.
select t.turn_id from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.message_sequence = $2 and m.automated
  and t.state = 'running' and t.stop_requested_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(t_session_id))
  |> pog.parameter(pog.int(t_message_sequence))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// An offered prefix must still match the journal when its engine acknowledges it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn withdraw(
  db: pog.Connection,
  session_id: String,
  sequence: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- An offered prefix must still match the journal when its engine acknowledges it.
update sessions.message set delivery = 'cancelled', target_turn_id = null
where session_id = $1 and sequence = $2 and delivery = 'current'
  and not offered and journal_key is null and request_key like 'task-comment/%';
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.int(sequence))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
