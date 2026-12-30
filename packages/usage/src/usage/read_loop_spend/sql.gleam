//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_loop_spend/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `used` query
/// defined in `./src/usage/read_loop_spend/sql/used.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UsedRow {
  UsedRow(used_micro: Int)
}

/// Holds and charges of the same loop are counted across budget periods.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn used(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(UsedRow), pog.QueryError) {
  let decoder = {
    use used_micro <- decode.field(0, decode.int)
    decode.success(UsedRow(used_micro:))
  }

  "-- Holds and charges of the same loop are counted across budget periods.
select coalesce(sum(used_micro), 0)::bigint as used_micro
from usage.share_total
where account = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
