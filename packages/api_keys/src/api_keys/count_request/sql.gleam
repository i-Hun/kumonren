//// This module contains the code to run the sql queries defined in
//// `./src/api_keys/count_request/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `count_request` query
/// defined in `./src/api_keys/count_request/sql/count_request.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountRequestRow {
  CountRequestRow(used: Int, seconds_left: Int)
}

/// Runs the `count_request` query
/// defined in `./src/api_keys/count_request/sql/count_request.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_request(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(CountRequestRow), pog.QueryError) {
  let decoder = {
    use used <- decode.field(0, decode.int)
    use seconds_left <- decode.field(1, decode.int)
    decode.success(CountRequestRow(used:, seconds_left:))
  }

  "insert into api_keys.request_window as w (owner, minute, used)
values ($1, floor(extract(epoch from clock_timestamp()) / 60)::bigint, 1)
on conflict (owner) do update
set
  used = case
    when w.minute >= excluded.minute then least(w.used, 1000000000) + 1
    else 1
  end,
  minute = greatest(w.minute, excluded.minute)
returning
  used,
  (60 - floor(extract(epoch from clock_timestamp()))::bigint % 60)::bigint
    as seconds_left;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
