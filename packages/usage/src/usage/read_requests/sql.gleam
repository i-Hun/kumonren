//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_requests/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `requests_of_turns` query
/// defined in `./src/usage/read_requests/sql/requests_of_turns.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RequestsOfTurnsRow {
  RequestsOfTurnsRow(request_id: String)
}

/// The requests that these turns paid for.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn requests_of_turns(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(RequestsOfTurnsRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(RequestsOfTurnsRow(request_id:))
  }

  "-- The requests that these turns paid for.
select request_id
from usage.reservation
where turn_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
