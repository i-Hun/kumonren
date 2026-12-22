//// This module contains the code to run the sql queries defined in
//// `./src/sessions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `lock_turn` query
/// defined in `./src/sessions/sql/lock_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockTurnRow {
  LockTurnRow(turn_id: String)
}

/// Locks the turn row until commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(LockTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(LockTurnRow(turn_id:))
  }

  "-- Locks the turn row until commit.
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

/// Marks the turn stopped and keeps the time of the first request to stop.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_stopped(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Marks the turn stopped and keeps the time of the first request to stop.
update sessions.turn
set
  state = 'stopped',
  stop_requested_at = coalesce(stop_requested_at, clock_timestamp()),
  finished_at = clock_timestamp()
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_turn` query
/// defined in `./src/sessions/sql/read_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadTurnRow {
  ReadTurnRow(
    turn_id: String,
    session_id: String,
    state: String,
    claim_key: Option(String),
    claim_number: Int,
    lease_live: Bool,
    stop_requested: Bool,
    failure_code: Option(String),
    question: String,
    answer: Option(String),
    private_draft: Option(String),
  )
}

/// Every fact of a turn whose row lock the caller holds. It is a statement of
/// its own: a statement that waits for the lock may read the clock and the
/// answer before the wait.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_turn(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    use state <- decode.field(2, decode.string)
    use claim_key <- decode.field(3, decode.optional(decode.string))
    use claim_number <- decode.field(4, decode.int)
    use lease_live <- decode.field(5, decode.bool)
    use stop_requested <- decode.field(6, decode.bool)
    use failure_code <- decode.field(7, decode.optional(decode.string))
    use question <- decode.field(8, decode.string)
    use answer <- decode.field(9, decode.optional(decode.string))
    use private_draft <- decode.field(10, decode.optional(decode.string))
    decode.success(ReadTurnRow(
      turn_id:,
      session_id:,
      state:,
      claim_key:,
      claim_number:,
      lease_live:,
      stop_requested:,
      failure_code:,
      question:,
      answer:,
      private_draft:,
    ))
  }

  "-- Every fact of a turn whose row lock the caller holds. It is a statement of
-- its own: a statement that waits for the lock may read the clock and the
-- answer before the wait.
select
  t.turn_id,
  t.session_id,
  t.state,
  t.claim_key,
  t.claim_number,
  coalesce(t.lease_expires_at > clock_timestamp(), false) as lease_live,
  t.stop_requested_at is not null as stop_requested,
  t.failure_code,
  m.body as question,
  a.body as answer,
  a.private_draft
from sessions.turn t
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
left join sessions.answer a on a.turn_id = t.turn_id
where t.turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
