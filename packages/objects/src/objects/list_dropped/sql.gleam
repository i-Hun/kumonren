//// This module contains the code to run the sql queries defined in
//// `./src/objects/list_dropped/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_dropped` query
/// defined in `./src/objects/list_dropped/sql/list_dropped.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListDroppedRow {
  ListDroppedRow(name: String)
}

/// The objects whose record went away in the last twelve hours. An older one may
/// be deleted at any moment.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_dropped(
  db: pog.Connection,
) -> Result(pog.Returned(ListDroppedRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(ListDroppedRow(name:))
  }

  "-- The objects whose record went away in the last twelve hours. An older one may
-- be deleted at any moment.
select name
from objects.stray
where state = 'dropped' and since > clock_timestamp() - interval '12 hours'
order by name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
