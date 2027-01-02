//// This module contains the code to run the sql queries defined in
//// `./test/autonomy/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `insert_unknown_aspects` query
/// defined in `./test/autonomy/sql/insert_unknown_aspects.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_unknown_aspects(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into autonomy.difference (person, aspect, value)
values ($1, 'future-agent-aspect', 'agent'), ($1, 'future-ask-aspect', 'ask');
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `stored_aspects` query
/// defined in `./test/autonomy/sql/stored_aspects.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type StoredAspectsRow {
  StoredAspectsRow(aspect: String, value: String)
}

/// Runs the `stored_aspects` query
/// defined in `./test/autonomy/sql/stored_aspects.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn stored_aspects(
  db: pog.Connection,
  person: String,
) -> Result(pog.Returned(StoredAspectsRow), pog.QueryError) {
  let decoder = {
    use aspect <- decode.field(0, decode.string)
    use value <- decode.field(1, decode.string)
    decode.success(StoredAspectsRow(aspect:, value:))
  }

  "select aspect, value
from autonomy.difference
where person = $1
order by aspect;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
