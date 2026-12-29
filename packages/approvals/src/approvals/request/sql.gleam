//// This module contains the code to run the sql queries defined in
//// `./src/approvals/request/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Stores an open question. The same request id at the same moment waits here
/// and then inserts nothing; the caller compares it with the stored row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_request(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: List(String),
  arg_7: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Stores an open question. The same request id at the same moment waits here
-- and then inserts nothing; the caller compares it with the stored row.
insert into approvals.request (
  request_id,
  turn_id,
  tool,
  arguments,
  action_digest,
  approvers,
  expires_at
)
values (
  $1, $2, $3, $4, $5, $6,
  clock_timestamp() + $7::int * interval '1 second'
)
on conflict (request_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_6))
  |> pog.parameter(pog.int(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
