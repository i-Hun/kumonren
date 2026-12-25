//// This module contains the code to run the sql queries defined in
//// `./src/images/list_turns/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_turns` query
/// defined in `./src/images/list_turns/sql/list_turns.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListTurnsRow {
  ListTurnsRow(turn_id: String)
}

/// The turns that have images.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_turns(
  db: pog.Connection,
) -> Result(pog.Returned(ListTurnsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(ListTurnsRow(turn_id:))
  }

  "-- The turns that have images.
select distinct turn_id
from images.image
order by turn_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
