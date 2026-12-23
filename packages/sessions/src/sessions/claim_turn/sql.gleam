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

/// The key may change while the parent lock waits. Recheck it on the turn.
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

  "-- The key may change while the parent lock waits. Recheck it on the turn.
select t.turn_id
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
where t.claim_key = $1
for update of s;
"
  |> pog.query
  |> pog.parameter(pog.text(t_claim_key))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_waiting_turn` query
/// defined in `./src/sessions/claim_turn/sql/lock_waiting_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockWaitingTurnRow {
  LockWaitingTurnRow(turn_id: String)
}

/// Refresh eligibility after taking the parent lock. A candidate seen in an
/// older snapshot might now have a live lease, a stop request or an answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_waiting_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(LockWaitingTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(LockWaitingTurnRow(turn_id:))
  }

  "-- Refresh eligibility after taking the parent lock. A candidate seen in an
-- older snapshot might now have a live lease, a stop request or an answer.
select turn_id from sessions.turn
where turn_id = $1 and state = 'running' and stop_requested_at is null
  and (claim_key is null or lease_expires_at <= clock_timestamp())
for update skip locked;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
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

/// Lock the parent of the oldest candidate; recheck eligibility in a fresh
/// statement before giving the turn to an engine.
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

  "-- Lock the parent of the oldest candidate; recheck eligibility in a fresh
-- statement before giving the turn to an engine.
select t.turn_id
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
where t.state = 'running'
  and t.stop_requested_at is null
  and (t.claim_key is null or t.lease_expires_at <= clock_timestamp())
order by t.created_at, t.turn_id
limit 1
for update of s skip locked;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
