//// This module contains the code to run the sql queries defined in
//// `./src/instructions/write/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `add` query
/// defined in `./src/instructions/write/sql/add.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AddRow {
  AddRow(number: Int)
}

/// Runs the `add` query
/// defined in `./src/instructions/write/sql/add.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
) -> Result(pog.Returned(AddRow), pog.QueryError) {
  let decoder = {
    use number <- decode.field(0, decode.int)
    decode.success(AddRow(number:))
  }

  "insert into instructions.version (person, number, text)
values ($1, $2, $3)
on conflict (person, number) do nothing
returning number
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `newest` query
/// defined in `./src/instructions/write/sql/newest.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NewestRow {
  NewestRow(number: Int, text: String, written_at: Timestamp)
}

/// Runs the `newest` query
/// defined in `./src/instructions/write/sql/newest.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn newest(
  db: pog.Connection,
  person: String,
) -> Result(pog.Returned(NewestRow), pog.QueryError) {
  let decoder = {
    use number <- decode.field(0, decode.int)
    use text <- decode.field(1, decode.string)
    use written_at <- decode.field(2, pog.timestamp_decoder())
    decode.success(NewestRow(number:, text:, written_at:))
  }

  "select number, text, written_at at time zone 'utc' as written_at
from instructions.version
where person = $1
order by number desc
limit 1
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
