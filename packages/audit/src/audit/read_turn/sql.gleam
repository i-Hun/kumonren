//// This module contains the code to run the sql queries defined in
//// `./src/audit/read_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `list_events` query
/// defined in `./src/audit/read_turn/sql/list_events.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListEventsRow {
  ListEventsRow(
    sequence: Int,
    kind: String,
    facts: String,
    created_at: Timestamp,
  )
}

/// The events of one turn in order. Squirrel has no timestamptz, so the time is
/// cast to a timestamp at UTC; the pog decoder reads a timestamp as UTC.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_events(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ListEventsRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use facts <- decode.field(2, decode.string)
    use created_at <- decode.field(3, pog.timestamp_decoder())
    decode.success(ListEventsRow(sequence:, kind:, facts:, created_at:))
  }

  "-- The events of one turn in order. Squirrel has no timestamptz, so the time is
-- cast to a timestamp at UTC; the pog decoder reads a timestamp as UTC.
select
  sequence,
  kind,
  facts,
  created_at at time zone 'utc' as created_at
from audit.event
where turn_id = $1
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_late_events` query
/// defined in `./src/audit/read_turn/sql/list_late_events.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListLateEventsRow {
  ListLateEventsRow(
    sequence: Int,
    kind: String,
    facts: String,
    created_at: Timestamp,
  )
}

/// Money of one turn recorded after its final event, in order. Squirrel has no
/// timestamptz, so the time is cast to a timestamp at UTC; the pog decoder reads
/// a timestamp as UTC.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_late_events(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ListLateEventsRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use facts <- decode.field(2, decode.string)
    use created_at <- decode.field(3, pog.timestamp_decoder())
    decode.success(ListLateEventsRow(sequence:, kind:, facts:, created_at:))
  }

  "-- Money of one turn recorded after its final event, in order. Squirrel has no
-- timestamptz, so the time is cast to a timestamp at UTC; the pog decoder reads
-- a timestamp as UTC.
select
  sequence,
  kind,
  facts,
  created_at at time zone 'utc' as created_at
from audit.late_event
where turn_id = $1
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
