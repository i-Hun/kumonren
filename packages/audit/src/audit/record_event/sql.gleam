//// This module contains the code to run the sql queries defined in
//// `./src/audit/record_event/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/json.{type Json}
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

/// Stores the event even if the turn has a final event.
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

  "-- Stores the event even if the turn has a final event.
with next as (
  insert into audit.turn_counter (turn_id, last_sequence)
  values ($1, 1)
  on conflict (turn_id) do update set last_sequence = turn_counter.last_sequence + 1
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
