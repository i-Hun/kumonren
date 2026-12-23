//// This module contains the code to run the sql queries defined in
//// `./test/sessions/lock_holder/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Allows the parent lookup (ACCESS SHARE on turn), but not a fresh
/// SELECT FOR UPDATE on turn (ROW SHARE), even for a missing id.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn block_turn_writes(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Allows the parent lookup (ACCESS SHARE on turn), but not a fresh
-- SELECT FOR UPDATE on turn (ROW SHARE), even for a missing id.
lock table sessions.turn in exclusive mode;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_turn` query
/// defined in `./test/sessions/lock_holder/sql/hold_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldTurnRow {
  HoldTurnRow(turn_id: String)
}

/// Holds the row lock of a turn, so that a request of another engine waits.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(HoldTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(HoldTurnRow(turn_id:))
  }

  "-- Holds the row lock of a turn, so that a request of another engine waits.
select turn_id
from sessions.turn
where turn_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting_on_us` query
/// defined in `./test/sessions/lock_holder/sql/waiting_on_us.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingOnUsRow {
  WaitingOnUsRow(pid: Int)
}

/// Synchronize with the claim blocked on our audit counter, not a timer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_on_us(
  db: pog.Connection,
) -> Result(pog.Returned(WaitingOnUsRow), pog.QueryError) {
  let decoder = {
    use pid <- decode.field(0, decode.int)
    decode.success(WaitingOnUsRow(pid:))
  }

  "-- Synchronize with the claim blocked on our audit counter, not a timer.
select pid from pg_stat_get_activity(null)
where pg_backend_pid() = any(pg_blocking_pids(pid))
limit 1;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
