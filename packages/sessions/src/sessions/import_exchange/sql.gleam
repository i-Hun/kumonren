//// This module contains the code to run the sql queries defined in
//// `./src/sessions/import_exchange/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// An imported message was written when the other platform got it, so the list
/// of conversations puts it at that time.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn date_message(
  db: pog.Connection,
  session_id: String,
  arg_2: Int,
  arg_3: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- An imported message was written when the other platform got it, so the list
-- of conversations puts it at that time.
update sessions.message
set created_at = to_timestamp($3)
where session_id = $1 and sequence = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.float(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The answer of an imported turn. There is no private draft of it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_answer(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The answer of an imported turn. There is no private draft of it.
insert into sessions.answer (turn_id, body, private_draft, created_at)
values ($1, $2, '', to_timestamp($3));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.float(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A turn that another platform ran and answered at the time $4, in seconds
/// since 1970. It was never claimed here; the constraints of a finished turn ask
/// for a claim, so it has one that no engine holds: its own id, over already.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_done_turn(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A turn that another platform ran and answered at the time $4, in seconds
-- since 1970. It was never claimed here; the constraints of a finished turn ask
-- for a claim, so it has one that no engine holds: its own id, over already.
insert into sessions.turn
  (turn_id, session_id, message_sequence, state, claim_key, claim_number,
   lease_expires_at, created_at, finished_at)
values
  ($1, $2, $3, 'done', $1, 1,
   to_timestamp($4), to_timestamp($4), to_timestamp($4));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.float(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `own_messages` query
/// defined in `./src/sessions/import_exchange/sql/own_messages.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OwnMessagesRow {
  OwnMessagesRow(written: Bool)
}

/// Whether somebody wrote into this session after it was imported: a message
/// whose request key is not one of an import.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn own_messages(
  db: pog.Connection,
  session_id: String,
  arg_2: String,
) -> Result(pog.Returned(OwnMessagesRow), pog.QueryError) {
  let decoder = {
    use written <- decode.field(0, decode.bool)
    decode.success(OwnMessagesRow(written:))
  }

  "-- Whether somebody wrote into this session after it was imported: a message
-- whose request key is not one of an import.
select exists (
  select 1 from sessions.message
  where session_id = $1 and not starts_with(request_key, $2)
) as written;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
