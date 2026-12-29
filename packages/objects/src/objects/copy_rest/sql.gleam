//// This module contains the code to run the sql queries defined in
//// `./src/objects/copy_rest/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `count_stray` query
/// defined in `./src/objects/copy_rest/sql/count_stray.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountStrayRow {
  CountStrayRow(found: Int)
}

/// Whether the object may be deleted soon. One that a backup may still need is
/// safe for another twelve hours, see list_dropped.sql.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_stray(
  db: pog.Connection,
  name: String,
) -> Result(pog.Returned(CountStrayRow), pog.QueryError) {
  let decoder = {
    use found <- decode.field(0, decode.int)
    decode.success(CountStrayRow(found:))
  }

  "-- Whether the object may be deleted soon. One that a backup may still need is
-- safe for another twelve hours, see list_dropped.sql.
select count(*) as found
from objects.stray
where name = $1
  and not (state = 'dropped' and since > clock_timestamp() - interval '12 hours');
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
