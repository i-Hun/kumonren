//// This module contains the code to run the sql queries defined in
//// `./src/sessions/fail_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `mark_failed` query
/// defined in `./src/sessions/fail_turn/sql/mark_failed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MarkFailedRow {
  MarkFailedRow(session_id: String)
}

/// Marks the turn failed with its code.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_failed(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(MarkFailedRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(MarkFailedRow(session_id:))
  }

  "-- Marks the turn failed with its code.
update sessions.turn
set state = 'failed', failure_code = $2, finished_at = clock_timestamp()
where turn_id = $1
returning session_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
