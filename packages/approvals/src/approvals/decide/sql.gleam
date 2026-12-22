//// This module contains the code to run the sql queries defined in
//// `./src/approvals/decide/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The rules decided already; the state here only protects the row from a
/// defect in them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn decide_request(
  db: pog.Connection,
  request_id: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The rules decided already; the state here only protects the row from a
-- defect in them.
update approvals.request
set state = $2, decided_by = $3, decided_at = clock_timestamp()
where request_id = $1 and state = 'open';
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
