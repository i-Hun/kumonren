//// This module contains the code to run the sql queries defined in
//// `./src/usage/set_budget/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Changes the limit and keeps the counters. It may go below what is used, the
/// next reservation is then refused by admit. The same limit changes no row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn upsert_budget(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Changes the limit and keeps the counters. It may go below what is used, the
-- next reservation is then refused by admit. The same limit changes no row.
insert into usage.budget (account, period, limit_micro)
values ($1, $2, $3)
on conflict (account, period) do update set limit_micro = excluded.limit_micro
where usage.budget.limit_micro is distinct from excluded.limit_micro;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
