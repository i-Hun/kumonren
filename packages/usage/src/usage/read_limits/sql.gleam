//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_limits/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_caps` query
/// defined in `./src/usage/read_limits/sql/list_caps.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListCapsRow {
  ListCapsRow(account: String, period: String, limit_micro: Int)
}

/// Every limit of a person or a team.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_caps(
  db: pog.Connection,
) -> Result(pog.Returned(ListCapsRow), pog.QueryError) {
  let decoder = {
    use account <- decode.field(0, decode.string)
    use period <- decode.field(1, decode.string)
    use limit_micro <- decode.field(2, decode.int)
    decode.success(ListCapsRow(account:, period:, limit_micro:))
  }

  "-- Every limit of a person or a team.
select account, period, limit_micro
from usage.cap
order by account, period;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
