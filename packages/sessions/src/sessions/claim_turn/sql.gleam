//// This module contains the code to run the sql queries defined in
//// `./src/sessions/claim_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_claimed_turn` query
/// defined in `./src/sessions/claim_turn/sql/find_claimed_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindClaimedTurnRow {
  FindClaimedTurnRow(turn_id: String)
}

/// Locks the turn last claimed with this key, if any.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_claimed_turn(
  db: pog.Connection,
  t_claim_key: String,
) -> Result(pog.Returned(FindClaimedTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(FindClaimedTurnRow(turn_id:))
  }

  "-- Locks the turn last claimed with this key, if any.
select t.turn_id
from sessions.turn t
where t.claim_key = $1
for update of t;
"
  |> pog.query
  |> pog.parameter(pog.text(t_claim_key))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Gives the locked turn to the claiming engine for a limited time.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn start_lease(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Gives the locked turn to the claiming engine for a limited time.
update sessions.turn
set
  claim_key = $2,
  claim_number = $3,
  lease_expires_at = clock_timestamp() + make_interval(secs => $4::int)
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_waiting_turn` query
/// defined in `./src/sessions/claim_turn/sql/take_waiting_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeWaitingTurnRow {
  TakeWaitingTurnRow(turn_id: String)
}

/// Locks the oldest running turn that no engine holds: it was never claimed, or
/// the lease of its claim ran out. A turn that must stop is given to nobody.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_waiting_turn(
  db: pog.Connection,
) -> Result(pog.Returned(TakeWaitingTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(TakeWaitingTurnRow(turn_id:))
  }

  "-- Locks the oldest running turn that no engine holds: it was never claimed, or
-- the lease of its claim ran out. A turn that must stop is given to nobody.
select t.turn_id
from sessions.turn t
where t.state = 'running'
  and t.stop_requested_at is null
  and (t.claim_key is null or t.lease_expires_at <= clock_timestamp())
order by t.created_at, t.turn_id
limit 1
for update of t skip locked;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
