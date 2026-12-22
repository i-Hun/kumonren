//// This module contains the code to run the sql queries defined in
//// `./src/sessions/close_stopped/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `take_silent_turn` query
/// defined in `./src/sessions/close_stopped/sql/take_silent_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeSilentTurnRow {
  TakeSilentTurnRow(turn_id: String)
}

/// Locks the turn that waits longest for an engine that must stop and is silent:
/// the lease of its claim ran out.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_silent_turn(
  db: pog.Connection,
) -> Result(pog.Returned(TakeSilentTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(TakeSilentTurnRow(turn_id:))
  }

  "-- Locks the turn that waits longest for an engine that must stop and is silent:
-- the lease of its claim ran out.
select t.turn_id
from sessions.turn t
where t.state = 'running'
  and t.stop_requested_at is not null
  and (t.claim_key is null or t.lease_expires_at <= clock_timestamp())
order by t.stop_requested_at, t.turn_id
limit 1
for update of t skip locked;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
