//// This module contains the code to run the sql queries defined in
//// `./src/usage/release/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Returns the hold of a reservation that costs nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_hold(
  db: pog.Connection,
  account: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Returns the hold of a reservation that costs nothing.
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

/// A row you get from running the `lock_reservation` query
/// defined in `./src/usage/release/sql/lock_reservation.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockReservationRow {
  LockReservationRow(
    turn_id: String,
    account: String,
    period: String,
    maximum_micro: Int,
    state: String,
  )
}

/// The row lock orders every change of one reservation. The state is read in
/// this statement, not together with a lock on a budget, so it is current.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_reservation(
  db: pog.Connection,
  request_id: String,
) -> Result(pog.Returned(LockReservationRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use account <- decode.field(1, decode.string)
    use period <- decode.field(2, decode.string)
    use maximum_micro <- decode.field(3, decode.int)
    use state <- decode.field(4, decode.string)
    decode.success(LockReservationRow(
      turn_id:,
      account:,
      period:,
      maximum_micro:,
      state:,
    ))
  }

  "-- The row lock orders every change of one reservation. The state is read in
-- this statement, not together with a lock on a budget, so it is current.
select turn_id, account, period, maximum_micro, state
from usage.reservation
where request_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `release_reservation` query
/// defined in `./src/usage/release/sql/release_reservation.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn release_reservation(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update usage.reservation
set state = 'released'
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
