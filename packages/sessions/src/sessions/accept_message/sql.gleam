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
  FindMessageRow(sequence: Int, body: String, delivery: String)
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
    use delivery <- decode.field(2, decode.string)
    decode.success(FindMessageRow(sequence:, body:, delivery:))
  }

  "-- The message stored earlier under this request key, if any.
select sequence, body, delivery
from sessions.message
where session_id = $1 and request_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Stores one accepted message.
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
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Stores one accepted message.
insert into sessions.message (session_id, sequence, request_key, body, delivery)
values ($1, $2, $3, $4, 'next');
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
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

/// Creates the session on its first message and locks its row until commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_session(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockSessionRow), pog.QueryError) {
  let decoder = {
    use last_sequence <- decode.field(0, decode.int)
    decode.success(LockSessionRow(last_sequence:))
  }

  "-- Creates the session on its first message and locks its row until commit.
insert into sessions.session (session_id)
values ($1)
on conflict (session_id) do update set session_id = excluded.session_id
returning last_sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
