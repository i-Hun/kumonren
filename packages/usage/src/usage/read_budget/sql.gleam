//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_budget/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_budget` query
/// defined in `./src/usage/read_budget/sql/find_budget.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindBudgetRow {
  FindBudgetRow(limit_micro: Int, reserved_micro: Int, settled_micro: Int)
}

/// The budget as the hub shows it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_budget(
  db: pog.Connection,
  account: String,
  arg_2: String,
) -> Result(pog.Returned(FindBudgetRow), pog.QueryError) {
  let decoder = {
    use limit_micro <- decode.field(0, decode.int)
    use reserved_micro <- decode.field(1, decode.int)
    use settled_micro <- decode.field(2, decode.int)
    decode.success(FindBudgetRow(limit_micro:, reserved_micro:, settled_micro:))
  }

  "-- The budget as the hub shows it.
select limit_micro, reserved_micro, settled_micro
from usage.budget
where account = $1 and period = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(account))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
