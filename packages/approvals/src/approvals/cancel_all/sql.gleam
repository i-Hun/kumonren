//// This module contains the code to run the sql queries defined in
//// `./src/approvals/cancel_all/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `unused_requests` query
/// defined in `./src/approvals/cancel_all/sql/unused_requests.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UnusedRequestsRow {
  UnusedRequestsRow(request_id: String)
}

/// Every question that could still permit an action, locked until commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn unused_requests(
  db: pog.Connection,
) -> Result(pog.Returned(UnusedRequestsRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(UnusedRequestsRow(request_id:))
  }

  "-- Every question that could still permit an action, locked until commit.
select request_id
from approvals.request
where state in ('open', 'approved')
order by created_at, request_id
for update;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
