//// This module contains the code to run the sql queries defined in
//// `./src/audit/follow_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `read_after` query
/// defined in `./src/audit/follow_turn/sql/read_after.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadAfterRow {
  ReadAfterRow(
    last_sequence: Int,
    final_sequence: Option(Int),
    sequence: Option(Int),
    kind: Option(String),
    facts: Option(String),
    created_at: Timestamp,
  )
}

/// Events of one turn after a number and not after its final event. One
/// statement, so the counter and the events are one snapshot. A turn without a
/// new event is one row without an event; its time is a placeholder, because
/// squirrel cannot see that this expression may be null. Squirrel has no
/// timestamptz, so the time is cast to a timestamp at UTC.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_after(
  db: pog.Connection,
  turn_counter_turn_id: String,
  arg_2: Int,
  arg_3: Int,
) -> Result(pog.Returned(ReadAfterRow), pog.QueryError) {
  let decoder = {
    use last_sequence <- decode.field(0, decode.int)
    use final_sequence <- decode.field(1, decode.optional(decode.int))
    use sequence <- decode.field(2, decode.optional(decode.int))
    use kind <- decode.field(3, decode.optional(decode.string))
    use facts <- decode.field(4, decode.optional(decode.string))
    use created_at <- decode.field(5, pog.timestamp_decoder())
    decode.success(ReadAfterRow(
      last_sequence:,
      final_sequence:,
      sequence:,
      kind:,
      facts:,
      created_at:,
    ))
  }

  "-- Events of one turn after a number and not after its final event. One
-- statement, so the counter and the events are one snapshot. A turn without a
-- new event is one row without an event; its time is a placeholder, because
-- squirrel cannot see that this expression may be null. Squirrel has no
-- timestamptz, so the time is cast to a timestamp at UTC.
select
  turn_counter.last_sequence,
  turn_counter.final_sequence,
  event.sequence,
  event.kind,
  event.facts,
  coalesce(event.created_at, 'epoch') at time zone 'utc' as created_at
from audit.turn_counter
left join audit.event
  on event.turn_id = turn_counter.turn_id
  and event.sequence > $2
  and event.sequence <= coalesce(turn_counter.final_sequence, turn_counter.last_sequence)
where turn_counter.turn_id = $1
order by event.sequence
limit $3;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_counter_turn_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
