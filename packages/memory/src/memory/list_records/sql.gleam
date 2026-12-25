//// This module contains the code to run the sql queries defined in
//// `./src/memory/list_records/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `list_own` query
/// defined in `./src/memory/list_records/sql/list_own.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListOwnRow {
  ListOwnRow(
    record_id: String,
    author: String,
    turn_id: Option(String),
    text: String,
    created_at: Timestamp,
    updated_at: Timestamp,
  )
}

/// Runs the `list_own` query
/// defined in `./src/memory/list_records/sql/list_own.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_own(
  db: pog.Connection,
  person: String,
) -> Result(pog.Returned(ListOwnRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    use author <- decode.field(1, decode.string)
    use turn_id <- decode.field(2, decode.optional(decode.string))
    use text <- decode.field(3, decode.string)
    use created_at <- decode.field(4, pog.timestamp_decoder())
    use updated_at <- decode.field(5, pog.timestamp_decoder())
    decode.success(ListOwnRow(
      record_id:,
      author:,
      turn_id:,
      text:,
      created_at:,
      updated_at:,
    ))
  }

  "select record_id, author, turn_id, text,
  created_at at time zone 'utc' as created_at,
  updated_at at time zone 'utc' as updated_at
from memory.record
where person = $1
order by created_at, record_id;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
