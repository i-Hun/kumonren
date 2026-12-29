//// This module contains the code to run the sql queries defined in
//// `./src/instructions/erase/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `erase_versions` query
/// defined in `./src/instructions/erase/sql/erase_versions.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_versions(
  db: pog.Connection,
  person: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from instructions.version
where person = $1
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
