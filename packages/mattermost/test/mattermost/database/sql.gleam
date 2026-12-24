//// This module contains the code to run the sql queries defined in
//// `./test/mattermost/database/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `forget_floor` query
/// defined in `./test/mattermost/database/sql/forget_floor.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_floor(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from mattermost.restored;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
