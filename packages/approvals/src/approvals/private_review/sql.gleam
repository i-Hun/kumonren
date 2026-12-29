//// This module contains the code to run the sql queries defined in
//// `./src/approvals/private_review/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `expire_private` query
/// defined in `./src/approvals/private_review/sql/expire_private.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn expire_private(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with expired as (
  select payload.request_id
  from approvals.private_pending as payload
  join approvals.request as request on request.request_id = payload.request_id
  where request.expires_at <= statement_timestamp()
  order by request.expires_at, payload.request_id
  limit 100
  for update of payload skip locked
)
delete from approvals.private_pending as payload using expired
where payload.request_id = expired.request_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `keep_private` query
/// defined in `./src/approvals/private_review/sql/keep_private.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_private(
  db: pog.Connection,
  request_id: String,
  action_digest: String,
  arg_3: String,
  arg_4: BitArray,
  arg_5: BitArray,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with marked as (
  update approvals.request
  set private_review = true
  where request_id = $1 and action_digest = $2
    and approvers = array[$3::text] and not private_review
    and state = 'open' and expires_at > clock_timestamp()
  returning request_id, action_digest
)
insert into approvals.private_pending (request_id, action_digest, owner_id, sealed, proof_verifier)
select request_id, action_digest, $3, $4::bytea, $5::bytea from marked;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.parameter(pog.text(action_digest))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.bytea(arg_4))
  |> pog.parameter(pog.bytea(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_private` query
/// defined in `./src/approvals/private_review/sql/read_private.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadPrivateRow {
  ReadPrivateRow(sealed: BitArray)
}

/// Runs the `read_private` query
/// defined in `./src/approvals/private_review/sql/read_private.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_private(
  db: pog.Connection,
  payload_request_id: String,
  payload_action_digest: String,
  payload_owner_id: String,
  request_state: String,
) -> Result(pog.Returned(ReadPrivateRow), pog.QueryError) {
  let decoder = {
    use sealed <- decode.field(0, decode.bit_array)
    decode.success(ReadPrivateRow(sealed:))
  }

  "select payload.sealed
from approvals.private_pending as payload
join approvals.request as request on request.request_id = payload.request_id
where payload.request_id = $1 and payload.action_digest = $2 and payload.owner_id = $3
  and request.state = $4 and request.expires_at > clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(payload_request_id))
  |> pog.parameter(pog.text(payload_action_digest))
  |> pog.parameter(pog.text(payload_owner_id))
  |> pog.parameter(pog.text(request_state))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
