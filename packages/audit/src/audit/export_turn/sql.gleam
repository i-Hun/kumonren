//// This module contains the code to run the sql queries defined in
//// `./src/audit/export_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The turn is never taken again.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_exported(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The turn is never taken again.
update audit.turn_export
set exported = true
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_ended_turn` query
/// defined in `./src/audit/export_turn/sql/take_ended_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeEndedTurnRow {
  TakeEndedTurnRow(turn_id: String)
}

/// Leases the turn that ended first of those that wait for their export. Two
/// hubs may choose the same turn at once; the second then waits for the row of
/// the first, finds its lease and gets no row, even though other turns wait. It
/// takes them on its next pass. A turn that was never taken goes before those
/// that failed, so failures cannot hold up the others.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_ended_turn(
  db: pog.Connection,
) -> Result(pog.Returned(TakeEndedTurnRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(TakeEndedTurnRow(turn_id:))
  }

  "-- Leases the turn that ended first of those that wait for their export. Two
-- hubs may choose the same turn at once; the second then waits for the row of
-- the first, finds its lease and gets no row, even though other turns wait. It
-- takes them on its next pass. A turn that was never taken goes before those
-- that failed, so failures cannot hold up the others.
with waiting as (
  select e.turn_id
  from audit.event e
  join audit.turn_counter c
    on c.turn_id = e.turn_id and c.final_sequence = e.sequence
  left join audit.turn_export x on x.turn_id = e.turn_id
  where e.kind in ('turn.done', 'turn.failed', 'turn.stopped')
    and e.created_at > now() - interval '1 hour'
    and (x.turn_id is null or (not x.exported and x.next_at <= now()))
  order by x.next_at nulls first, e.created_at, e.turn_id
  limit 1
)
insert into audit.turn_export as kept (turn_id, next_at)
select waiting.turn_id, now() + interval '1 minute'
from waiting
on conflict (turn_id) do update set next_at = excluded.next_at
where not kept.exported and kept.next_at <= now()
returning turn_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
