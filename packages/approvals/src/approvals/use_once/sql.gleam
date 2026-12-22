//// This module contains the code to run the sql queries defined in
//// `./src/approvals/use_once/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The permission to run the action. A repeat is refused by the rules; the
/// state here only protects the row from a defect in them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn use_request(
  db: pog.Connection,
  request_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The permission to run the action. A repeat is refused by the rules; the
-- state here only protects the row from a defect in them.
update approvals.request
set state = 'used'
where request_id = $1 and state = 'approved';
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
