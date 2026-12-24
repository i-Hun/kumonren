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

/// Whether no record names the object now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_stray(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(CountStrayRow), pog.QueryError) {
  let decoder = {
    use found <- decode.field(0, decode.int)
    decode.success(CountStrayRow(found:))
  }

  "-- Whether no record names the object now.
select count(*) as found
from objects.stray
where name = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
