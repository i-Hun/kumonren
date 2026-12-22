//// This module contains the code to run the sql queries defined in
//// `./test/usage/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Adds one microdollar to the reserved counter of one budget. A test uses this
/// to make a hold that no record explains.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bump_reserved(
  db: pog.Connection,
  account: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Adds one microdollar to the reserved counter of one budget. A test uses this
-- to make a hold that no record explains.
update usage.budget
set reserved_micro = reserved_micro + 1
where account = $1 and period = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(account))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Adds one microdollar to the settled counter of one budget. A test uses this
/// to make a debit that no record explains.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bump_settled(
  db: pog.Connection,
  account: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Adds one microdollar to the settled counter of one budget. A test uses this
-- to make a debit that no record explains.
update usage.budget
set settled_micro = settled_micro + 1
where account = $1 and period = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(account))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Changes a charge. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn change_charge(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Changes a charge. The trigger must refuse this.
update usage.charge
set cost_micro = cost_micro + 1
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Deletes a charge. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_charge(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Deletes a charge. The trigger must refuse this.
delete from usage.charge
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A test returns the hold of one reservation to its budget, as if the
/// reservation never held it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_reservation_hold(
  db: pog.Connection,
  account: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A test returns the hold of one reservation to its budget, as if the
-- reservation never held it.
update usage.budget
set reserved_micro = reserved_micro - $3
where account = $1 and period = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(account))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Puts the reserved counter of one budget back, at the end of the drift test.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn restore_reserved(
  db: pog.Connection,
  account: String,
  arg_2: String,
  reserved_micro: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Puts the reserved counter of one budget back, at the end of the drift test.
update usage.budget
set reserved_micro = $3
where account = $1 and period = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(account))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(reserved_micro))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Puts the settled counter of one budget back, at the end of the drift test.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn restore_settled(
  db: pog.Connection,
  account: String,
  arg_2: String,
  settled_micro: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Puts the settled counter of one budget back, at the end of the drift test.
update usage.budget
set settled_micro = $3
where account = $1 and period = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(account))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(settled_micro))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A test sets the state of one reservation, e.g. to show a settled reservation
/// that has no charge.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_reservation_state(
  db: pog.Connection,
  arg_1: String,
  state: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A test sets the state of one reservation, e.g. to show a settled reservation
-- that has no charge.
update usage.reservation
set state = $2
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(state))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Empties the journal. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn truncate_charges(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Empties the journal. The trigger must refuse this.
truncate usage.charge;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
