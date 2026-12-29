//// This module contains the code to run the sql queries defined in
//// `./src/instructions/read/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `in_use_at` query
/// defined in `./src/instructions/read/sql/in_use_at.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type InUseAtRow {
  InUseAtRow(number: Int, text: String, written_at: Timestamp)
}

/// Runs the `in_use_at` query
/// defined in `./src/instructions/read/sql/in_use_at.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn in_use_at(
  db: pog.Connection,
  person: String,
  arg_2: Timestamp,
) -> Result(pog.Returned(InUseAtRow), pog.QueryError) {
  let decoder = {
    use number <- decode.field(0, decode.int)
    use text <- decode.field(1, decode.string)
    use written_at <- decode.field(2, pog.timestamp_decoder())
    decode.success(InUseAtRow(number:, text:, written_at:))
  }

  "select number, text, written_at at time zone 'utc' as written_at
from instructions.version
where person = $1 and written_at at time zone 'utc' <= $2
order by number desc
limit 1
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.timestamp(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `of_number` query
/// defined in `./src/instructions/read/sql/of_number.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OfNumberRow {
  OfNumberRow(number: Int, text: String, written_at: Timestamp)
}

/// Runs the `of_number` query
/// defined in `./src/instructions/read/sql/of_number.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn of_number(
  db: pog.Connection,
  person: String,
  number: Int,
) -> Result(pog.Returned(OfNumberRow), pog.QueryError) {
  let decoder = {
    use number <- decode.field(0, decode.int)
    use text <- decode.field(1, decode.string)
    use written_at <- decode.field(2, pog.timestamp_decoder())
    decode.success(OfNumberRow(number:, text:, written_at:))
  }

  "select number, text, written_at at time zone 'utc' as written_at
from instructions.version
where person = $1 and number = $2
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.int(number))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `recent` query
/// defined in `./src/instructions/read/sql/recent.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RecentRow {
  RecentRow(number: Int, text: String, written_at: Timestamp)
}

/// Runs the `recent` query
/// defined in `./src/instructions/read/sql/recent.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn recent(
  db: pog.Connection,
  person: String,
) -> Result(pog.Returned(RecentRow), pog.QueryError) {
  let decoder = {
    use number <- decode.field(0, decode.int)
    use text <- decode.field(1, decode.string)
    use written_at <- decode.field(2, pog.timestamp_decoder())
    decode.success(RecentRow(number:, text:, written_at:))
  }

  "select number, text, written_at at time zone 'utc' as written_at
from instructions.version
where person = $1
order by number desc
limit 50
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
