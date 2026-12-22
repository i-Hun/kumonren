//// This module contains the code to run the sql queries defined in
//// `./test/sessions/lock_holder/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `hold_turn` query
/// defined in `./test/sessions/lock_holder/sql/hold_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldTurnRow {
  HoldTurnRow(turn_id: String)
}

/// Holds the row lock of a turn, so that a request of another engine waits.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(HoldTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(HoldTurnRow(turn_id:))
  }

  "-- Holds the row lock of a turn, so that a request of another engine waits.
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
