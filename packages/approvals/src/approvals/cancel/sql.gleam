//// This module contains the code to run the sql queries defined in
//// `./src/approvals/cancel/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The decision stays in the row: an approved request may be cancelled too.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn cancel_request(
  db: pog.Connection,
  request_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The decision stays in the row: an approved request may be cancelled too.
update approvals.request
set state = 'cancelled'
where request_id = $1 and state in ('open', 'approved');
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
