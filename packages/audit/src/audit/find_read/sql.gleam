//// This module contains the code to run the sql queries defined in
//// `./src/audit/find_read/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/json.{type Json}
import pog

/// A row you get from running the `read_within_hour` query
/// defined in `./src/audit/find_read/sql/read_within_hour.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadWithinHourRow {
  ReadWithinHourRow(id: Int)
}

/// Runs the `read_within_hour` query
/// defined in `./src/audit/find_read/sql/read_within_hour.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_within_hour(
  db: pog.Connection,
  actor: String,
  target: String,
  facts: Json,
) -> Result(pog.Returned(ReadWithinHourRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    decode.success(ReadWithinHourRow(id:))
  }

  "select id from audit.action
where target = $2 and actor = $1 and name = 'data.read' and facts = $3
  and created_at > now() - interval '1 hour'
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(actor))
  |> pog.parameter(pog.text(target))
  |> pog.parameter(pog.text(json.to_string(facts)))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
