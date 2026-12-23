//// This module contains the code to run the sql queries defined in
//// `./src/sessions/complete_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_pending` query
/// defined in `./src/sessions/complete_turn/sql/find_pending.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindPendingRow {
  FindPendingRow(sequence: Int)
}

/// The session and turn stay locked until the answer commits.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_pending(
  db: pog.Connection,
  target_turn_id: String,
) -> Result(pog.Returned(FindPendingRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    decode.success(FindPendingRow(sequence:))
  }

  "-- The session and turn stay locked until the answer commits.
select sequence from sessions.message
where target_turn_id = $1 and journal_key is null
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(target_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `finish_turn` query
/// defined in `./src/sessions/complete_turn/sql/finish_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FinishTurnRow {
  FinishTurnRow(session_id: String)
}

/// Marks the turn done.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn finish_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(FinishTurnRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(FinishTurnRow(session_id:))
  }

  "-- Marks the turn done.
update sessions.turn
set state = 'done', finished_at = clock_timestamp()
where turn_id = $1
returning session_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Stores the answer and the private draft of one turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_answer(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Stores the answer and the private draft of one turn.
insert into sessions.answer (turn_id, body, private_draft)
values ($1, $2, $3);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
