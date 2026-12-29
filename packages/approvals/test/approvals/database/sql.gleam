//// This module contains the code to run the sql queries defined in
//// `./test/approvals/database/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A test moves a request far enough into the past to be expired for any
/// allowed time to live.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn expire_request(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A test moves a request far enough into the past to be expired for any
-- allowed time to live.
update approvals.request
set
  created_at = created_at - interval '8 days',
  expires_at = expires_at - interval '8 days'
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A test replaces the approvers without the rules of the module.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn force_approvers(
  db: pog.Connection,
  arg_1: String,
  approvers: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A test replaces the approvers without the rules of the module.
update approvals.request
set approvers = $2
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, approvers))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `force_deadline_before_creation` query
/// defined in `./test/approvals/database/sql/force_deadline_before_creation.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn force_deadline_before_creation(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update approvals.request
set expires_at = created_at
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A test writes a decision without the rules of the module.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn force_decision(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A test writes a decision without the rules of the module.
update approvals.request
set state = $2, decided_by = $3, decided_at = clock_timestamp()
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A test changes the state and leaves the decision as it is.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn force_state(
  db: pog.Connection,
  arg_1: String,
  state: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A test changes the state and leaves the decision as it is.
update approvals.request
set state = $2
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(state))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_request` query
/// defined in `./test/approvals/database/sql/hold_request.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldRequestRow {
  HoldRequestRow(request_id: String)
}

/// A test holds the row, so that another call waits for the lock.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_request(
  db: pog.Connection,
  request_id: String,
) -> Result(pog.Returned(HoldRequestRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(HoldRequestRow(request_id:))
  }

  "-- A test holds the row, so that another call waits for the lock.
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

/// A row you get from running the `read_deadline` query
/// defined in `./test/approvals/database/sql/read_deadline.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadDeadlineRow {
  ReadDeadlineRow(deadline: String)
}

/// The deadline as text: a test only compares it with itself.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_deadline(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadDeadlineRow), pog.QueryError) {
  let decoder = {
    use deadline <- decode.field(0, decode.string)
    decode.success(ReadDeadlineRow(deadline:))
  }

  "-- The deadline as text: a test only compares it with itself.
select expires_at::text as deadline
from approvals.request
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
