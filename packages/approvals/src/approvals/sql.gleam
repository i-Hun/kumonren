//// This module contains the code to run the sql queries defined in
//// `./src/approvals/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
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

/// A row you get from running the `lock_request` query
/// defined in `./src/approvals/sql/lock_request.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockRequestRow {
  LockRequestRow(request_id: String)
}

/// The row lock orders every change of one request. Nothing else is read here:
/// this statement may read the clock before it waits for the lock.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_request(
  db: pog.Connection,
  request_id: String,
) -> Result(pog.Returned(LockRequestRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(LockRequestRow(request_id:))
  }

  "-- The row lock orders every change of one request. Nothing else is read here:
-- this statement may read the clock before it waits for the lock.
select request_id
from approvals.request
where request_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_request` query
/// defined in `./src/approvals/sql/read_request.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadRequestRow {
  ReadRequestRow(
    turn_id: String,
    tool: String,
    action_digest: String,
    approvers: List(String),
    state: String,
    decided_by: Option(String),
    private_review: Bool,
    expired: Bool,
  )
}

/// After a lock this is its own statement, so that the state and the clock are
/// read when the wait is over.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_request(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadRequestRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use tool <- decode.field(1, decode.string)
    use action_digest <- decode.field(2, decode.string)
    use approvers <- decode.field(3, decode.list(decode.string))
    use state <- decode.field(4, decode.string)
    use decided_by <- decode.field(5, decode.optional(decode.string))
    use private_review <- decode.field(6, decode.bool)
    use expired <- decode.field(7, decode.bool)
    decode.success(ReadRequestRow(
      turn_id:,
      tool:,
      action_digest:,
      approvers:,
      state:,
      decided_by:,
      private_review:,
      expired:,
    ))
  }

  "-- After a lock this is its own statement, so that the state and the clock are
-- read when the wait is over.
select
  turn_id,
  tool,
  action_digest,
  approvers,
  state,
  decided_by,
  private_review,
  expires_at <= clock_timestamp() as expired
from approvals.request
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
