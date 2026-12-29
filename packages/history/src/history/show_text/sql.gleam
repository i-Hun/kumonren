//// This module contains the code to run the sql queries defined in
//// `./src/history/show_text/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `add_part` query
/// defined in `./src/history/show_text/sql/add_part.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AddPartRow {
  AddPartRow(number: Int)
}

/// Stores the next part of the text of a turn that the caller has locked.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_part(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(AddPartRow), pog.QueryError) {
  let decoder = {
    use number <- decode.field(0, decode.int)
    decode.success(AddPartRow(number:))
  }

  "-- Stores the next part of the text of a turn that the caller has locked.
insert into history.text_part (turn_id, number, body)
select $1, coalesce(max(number), 0) + 1, $2
from history.text_part
where turn_id = $1
returning number;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_parts` query
/// defined in `./src/history/show_text/sql/list_parts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListPartsRow {
  ListPartsRow(number: Int, body: String)
}

/// The parts of a turn between two numbers, both included.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_parts(
  db: pog.Connection,
  turn_id: String,
  arg_2: Int,
  arg_3: Int,
) -> Result(pog.Returned(ListPartsRow), pog.QueryError) {
  let decoder = {
    use number <- decode.field(0, decode.int)
    use body <- decode.field(1, decode.string)
    decode.success(ListPartsRow(number:, body:))
  }

  "-- The parts of a turn between two numbers, both included.
select number, body
from history.text_part
where turn_id = $1 and number between $2 and $3
order by number;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
