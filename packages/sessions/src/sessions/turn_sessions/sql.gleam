//// This module contains the code to run the sql queries defined in
//// `./src/sessions/turn_sessions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `automated_openings` query
/// defined in `./src/sessions/turn_sessions/sql/automated_openings.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AutomatedOpeningsRow {
  AutomatedOpeningsRow(session_id: String, sequence: Int)
}

/// The exact automated opening of each named turn, not later messages.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn automated_openings(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(AutomatedOpeningsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    decode.success(AutomatedOpeningsRow(session_id:, sequence:))
  }

  "-- The exact automated opening of each named turn, not later messages.
select t.session_id, m.sequence
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.turn_id = any($1::text[]) and m.automated;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `automated_turns` query
/// defined in `./src/sessions/turn_sessions/sql/automated_turns.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AutomatedTurnsRow {
  AutomatedTurnsRow(
    session_id: String,
    sequence: Int,
    request_key: String,
    turn_id: String,
  )
}

/// No message or answer text, and no later personal turns in a run's session.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn automated_turns(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(AutomatedTurnsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    use request_key <- decode.field(2, decode.string)
    use turn_id <- decode.field(3, decode.string)
    decode.success(AutomatedTurnsRow(
      session_id:,
      sequence:,
      request_key:,
      turn_id:,
    ))
  }

  "-- No message or answer text, and no later personal turns in a run's session.
select t.session_id, m.sequence, m.request_key, t.turn_id
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = any($1::text[]) and m.automated;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `kept_opening` query
/// defined in `./src/sessions/turn_sessions/sql/kept_opening.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type KeptOpeningRow {
  KeptOpeningRow(turn_id: String)
}

/// Reads the exact opening under the caller's session lock, after rewind.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn kept_opening(
  db: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(pog.Returned(KeptOpeningRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(KeptOpeningRow(turn_id:))
  }

  "-- Reads the exact opening under the caller's session lock, after rewind.
select turn_id
from sessions.turn
where session_id = $1 and turn_id = $2 and undone_by is null;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `message_of_turn` query
/// defined in `./src/sessions/turn_sessions/sql/message_of_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MessageOfTurnRow {
  MessageOfTurnRow(request_key: String, body: String)
}

/// The request that opened the turn, independent of queue position.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn message_of_turn(
  db: pog.Connection,
  t_session_id: String,
  arg_2: String,
) -> Result(pog.Returned(MessageOfTurnRow), pog.QueryError) {
  let decoder = {
    use request_key <- decode.field(0, decode.string)
    use body <- decode.field(1, decode.string)
    decode.success(MessageOfTurnRow(request_key:, body:))
  }

  "-- The request that opened the turn, independent of queue position.
select m.request_key, m.body
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.turn_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(t_session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `openings_of_turns` query
/// defined in `./src/sessions/turn_sessions/sql/openings_of_turns.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpeningsOfTurnsRow {
  OpeningsOfTurnsRow(turn_id: String, body: String)
}

/// Those of these turns that belong to the session, with the message that opened
/// each.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn openings_of_turns(
  db: pog.Connection,
  t_session_id: String,
  arg_2: List(String),
) -> Result(pog.Returned(OpeningsOfTurnsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use body <- decode.field(1, decode.string)
    decode.success(OpeningsOfTurnsRow(turn_id:, body:))
  }

  "-- Those of these turns that belong to the session, with the message that opened
-- each.
select t.turn_id, m.body
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.session_id = $1 and t.turn_id = any($2::text[]);
"
  |> pog.query
  |> pog.parameter(pog.text(t_session_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sandbox_busy` query
/// defined in `./src/sessions/turn_sessions/sql/sandbox_busy.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SandboxBusyRow {
  SandboxBusyRow(busy: Bool)
}

/// A turn that has not ended and is or will be in this sandbox, or a call of the
/// launcher that nobody has seen end.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sandbox_busy(
  db: pog.Connection,
  o_sandbox_name: String,
) -> Result(pog.Returned(SandboxBusyRow), pog.QueryError) {
  let decoder = {
    use busy <- decode.field(0, decode.bool)
    decode.success(SandboxBusyRow(busy:))
  }

  "-- A turn that has not ended and is or will be in this sandbox, or a call of the
-- launcher that nobody has seen end.
select exists (
  select 1 from sessions.turn t
  join sessions.session s on s.session_id = t.session_id
  where t.state = 'running' and coalesce(t.sandbox_name, s.sandbox_name) = $1
) or exists (
  select 1 from sessions.sandbox_operation o
  where o.sandbox_name = $1 and o.finished_at is null
) as busy;
"
  |> pog.query
  |> pog.parameter(pog.text(o_sandbox_name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sandbox_of_session` query
/// defined in `./src/sessions/turn_sessions/sql/sandbox_of_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SandboxOfSessionRow {
  SandboxOfSessionRow(sandbox_name: String)
}

/// The sandbox where new turns of the session work.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sandbox_of_session(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(SandboxOfSessionRow), pog.QueryError) {
  let decoder = {
    use sandbox_name <- decode.field(0, decode.string)
    decode.success(SandboxOfSessionRow(sandbox_name:))
  }

  "-- The sandbox where new turns of the session work.
select sandbox_name from sessions.session where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sessions_of_turns` query
/// defined in `./src/sessions/turn_sessions/sql/sessions_of_turns.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SessionsOfTurnsRow {
  SessionsOfTurnsRow(turn_id: String, session_id: String)
}

/// The session of each of these turns. A turn that is not one of a session is
/// not in the answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sessions_of_turns(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(SessionsOfTurnsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    decode.success(SessionsOfTurnsRow(turn_id:, session_id:))
  }

  "-- The session of each of these turns. A turn that is not one of a session is
-- not in the answer.
select turn_id, session_id
from sessions.turn
where turn_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
