//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_unsent/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_unsent` query
/// defined in `./src/usage/read_unsent/sql/list_unsent.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListUnsentRow {
  ListUnsentRow(request_id: String)
}

/// Reservations that hold money and were not sent for `$1` seconds, oldest
/// first. One pass takes at most a thousand.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_unsent(
  db: pog.Connection,
  arg_1: Float,
) -> Result(pog.Returned(ListUnsentRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(ListUnsentRow(request_id:))
  }

  "-- Reservations that hold money and were not sent for `$1` seconds, oldest
-- first. One pass takes at most a thousand.
select request_id
from usage.reservation
where
  state = 'reserved'
  and created_at < clock_timestamp() - make_interval(secs => $1)
order by created_at
limit 1000;
"
  |> pog.query
  |> pog.parameter(pog.float(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
