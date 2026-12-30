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

/// Count each attributed reservation once, regardless of its budget period.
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

  "-- Count each attributed reservation once, regardless of its budget period.
select coalesce(sum(usage.counted_micro(r.state, r.maximum_micro, c.cost_micro)), 0)::bigint
  as used_micro
from usage.share s
join usage.reservation r on r.request_id = s.request_id
left join usage.charge c on c.request_id = r.request_id
where s.account = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
