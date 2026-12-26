//// This module contains the code to run the sql queries defined in
//// `./src/audit/record_event/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/option.{type Option}
import pog

/// Takes the next number of the turn and stores the event under it. The counter
/// row stays locked until the caller's transaction ends. A turn with a final
/// event takes no number, so nothing is stored.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn append_event(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Json,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Takes the next number of the turn and stores the event under it. The counter
-- row stays locked until the caller's transaction ends. A turn with a final
-- event takes no number, so nothing is stored.
with next as (
  insert into audit.turn_counter (turn_id, last_sequence)
  values ($1, 1)
  on conflict (turn_id) do update set last_sequence = turn_counter.last_sequence + 1
  where turn_counter.final_sequence is null
  returning last_sequence
)
insert into audit.event (turn_id, sequence, kind, facts)
select $1, next.last_sequence, $2, $3
from next;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(json.to_string(arg_3)))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Stores the event as the last one of the turn. A turn has one final event.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn append_final_event(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Json,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Stores the event as the last one of the turn. A turn has one final event.
with next as (
  insert into audit.turn_counter (turn_id, last_sequence, final_sequence)
  values ($1, 1, 1)
  on conflict (turn_id) do update set
    last_sequence = turn_counter.last_sequence + 1,
    final_sequence = turn_counter.last_sequence + 1
  where turn_counter.final_sequence is null
  returning last_sequence
)
insert into audit.event (turn_id, sequence, kind, facts)
select $1, next.last_sequence, $2, $3
from next;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(json.to_string(arg_3)))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Stores money of an admitted request that became known after the final event.
/// The journal of the turn stays closed; the event gets a number of its own
/// series under the counter row the caller already locked.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn append_late_event(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Json,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Stores money of an admitted request that became known after the final event.
-- The journal of the turn stays closed; the event gets a number of its own
-- series under the counter row the caller already locked.
insert into audit.late_event (turn_id, sequence, kind, facts)
values (
  $1,
  (select coalesce(max(sequence), 0) + 1 from audit.late_event where turn_id = $1),
  $2,
  $3
);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(json.to_string(arg_3)))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// As `append_event`, for a turn whose journal is known to exist: nothing is
/// stored when there is no counter, or when the turn has a final event.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn append_step(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
  arg_3: Json,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- As `append_event`, for a turn whose journal is known to exist: nothing is
-- stored when there is no counter, or when the turn has a final event.
with next as (
  update audit.turn_counter set last_sequence = last_sequence + 1
  where turn_id = $1 and final_sequence is null
  returning last_sequence
)
insert into audit.event (turn_id, sequence, kind, facts)
select $1, next.last_sequence, $2, $3
from next;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(json.to_string(arg_3)))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_counter` query
/// defined in `./src/audit/record_event/sql/lock_counter.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockCounterRow {
  LockCounterRow(final_sequence: Option(Int))
}

/// Locks the turn and tells whether its journal has a final event.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_counter(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(LockCounterRow), pog.QueryError) {
  let decoder = {
    use final_sequence <- decode.field(0, decode.optional(decode.int))
    decode.success(LockCounterRow(final_sequence:))
  }

  "-- Locks the turn and tells whether its journal has a final event.
select final_sequence
from audit.turn_counter
where turn_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
