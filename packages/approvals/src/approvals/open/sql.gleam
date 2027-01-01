//// This module contains the code to run the sql queries defined in
//// `./src/approvals/open/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `open_requests` query
/// defined in `./src/approvals/open/sql/open_requests.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpenRequestsRow {
  OpenRequestsRow(turn_id: String, request_id: String, tool: String)
}

/// The newest question of each of these turns that still takes an answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn open_requests(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(OpenRequestsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use request_id <- decode.field(1, decode.string)
    use tool <- decode.field(2, decode.string)
    decode.success(OpenRequestsRow(turn_id:, request_id:, tool:))
  }

  "-- The newest question of each of these turns that still takes an answer.
select distinct on (turn_id) turn_id, request_id, tool
from approvals.request
where turn_id = any($1::text[])
  and state = 'open'
  and expires_at > clock_timestamp()
order by turn_id, created_at desc;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `used_requests` query
/// defined in `./src/approvals/open/sql/used_requests.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UsedRequestsRow {
  UsedRequestsRow(request_id: String)
}

/// Those of these requests whose yes was used.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn used_requests(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(UsedRequestsRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(UsedRequestsRow(request_id:))
  }

  "-- Those of these requests whose yes was used.
select request_id
from approvals.request
where request_id = any($1::text[]) and state = 'used';
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
