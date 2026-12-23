//// This module contains the code to run the sql queries defined in
//// `./src/sessions/stop_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Stores the wish to stop for the engine that holds the turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn request_stop(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Stores the wish to stop for the engine that holds the turn.
update sessions.turn
-- Keep the sandbox through the 30-second silence window even if the
-- engine learned of Stop at the very end of its lease. No work can renew
-- this deadline. Admitted operations keep their own fence after confirmation.
set stop_requested_at = clock_timestamp(),
    lease_expires_at = case when sandbox_name = '' then lease_expires_at
      else lease_expires_at + make_interval(secs => $2::int) end
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
