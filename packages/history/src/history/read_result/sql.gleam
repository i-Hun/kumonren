//// This module contains the code to run the sql queries defined in
//// `./src/history/read_result/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_event` query
/// defined in `./src/history/read_result/sql/find_event.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindEventRow {
  FindEventRow(sequence: Int, kind: String, body: String)
}

/// One event of a turn by its number.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_event(
  db: pog.Connection,
  turn_id: String,
  arg_2: Int,
) -> Result(pog.Returned(FindEventRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use body <- decode.field(2, decode.string)
    decode.success(FindEventRow(sequence:, kind:, body:))
  }

  "-- One event of a turn by its number.
select sequence, kind, body
from history.event
where turn_id = $1 and sequence = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
