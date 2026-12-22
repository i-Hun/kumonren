//// This module contains the code to run the sql queries defined in
//// `./src/history/read_history/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_events` query
/// defined in `./src/history/read_history/sql/list_events.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListEventsRow {
  ListEventsRow(sequence: Int, kind: String, body: String)
}

/// The full history of a turn in order.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_events(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ListEventsRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use body <- decode.field(2, decode.string)
    decode.success(ListEventsRow(sequence:, kind:, body:))
  }

  "-- The full history of a turn in order.
select sequence, kind, body
from history.event
where turn_id = $1
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
