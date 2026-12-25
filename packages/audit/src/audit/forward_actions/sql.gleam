//// This module contains the code to run the sql queries defined in
//// `./src/audit/forward_actions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Ends the lease. The position never goes back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn move_position(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Ends the lease. The position never goes back.
update audit.forwarding
set sent = greatest(sent, $1), next_at = now()
where only_row;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_position` query
/// defined in `./src/audit/forward_actions/sql/take_position.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakePositionRow {
  TakePositionRow(sent: Int)
}

/// Leases the position for a minute. No row: another hub has it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_position(
  db: pog.Connection,
) -> Result(pog.Returned(TakePositionRow), pog.QueryError) {
  let decoder = {
    use sent <- decode.field(0, decode.int)
    decode.success(TakePositionRow(sent:))
  }

  "-- Leases the position for a minute. No row: another hub has it.
update audit.forwarding
set next_at = now() + interval '1 minute'
where only_row and next_at <= now()
returning sent;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
