//// This module contains the code to run the sql queries defined in
//// `./src/usage/mark_sent/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `lock_reservation` query
/// defined in `./src/usage/mark_sent/sql/lock_reservation.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockReservationRow {
  LockReservationRow(turn_id: String, maximum_micro: Int, state: String)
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
    use maximum_micro <- decode.field(1, decode.int)
    use state <- decode.field(2, decode.string)
    decode.success(LockReservationRow(turn_id:, maximum_micro:, state:))
  }

  "-- The row lock orders every change of one reservation. The state is read in
-- this statement, not together with a lock on a budget, so it is current.
select turn_id, maximum_micro, state
from usage.reservation
where request_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The permission to send. A repeat is refused by the decision, not here.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_reservation_sent(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The permission to send. A repeat is refused by the decision, not here.
update usage.reservation
set state = 'sent', sent_at = clock_timestamp()
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_sent_age` query
/// defined in `./src/usage/mark_sent/sql/read_sent_age.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadSentAgeRow {
  ReadSentAgeRow(age_ms: Int)
}

/// How long ago the request was sent, by the clock of the database.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_sent_age(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadSentAgeRow), pog.QueryError) {
  let decoder = {
    use age_ms <- decode.field(0, decode.int)
    decode.success(ReadSentAgeRow(age_ms:))
  }

  "-- How long ago the request was sent, by the clock of the database.
select
  floor(
    extract(epoch from clock_timestamp() - coalesce(sent_at, created_at)) * 1000
  )::bigint as age_ms
from usage.reservation
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
