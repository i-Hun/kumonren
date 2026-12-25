//// This module contains the code to run the sql queries defined in
//// `./src/history/read_history/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `count_replies` query
/// defined in `./src/history/read_history/sql/count_replies.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountRepliesRow {
  CountRepliesRow(replies: Int)
}

/// A replay resumes at the next model request, not at a summary or tool event.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_replies(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(CountRepliesRow), pog.QueryError) {
  let decoder = {
    use replies <- decode.field(0, decode.int)
    decode.success(CountRepliesRow(replies:))
  }

  "-- A replay resumes at the next model request, not at a summary or tool event.
select count(*) as replies from history.event
where turn_id = $1 and kind = 'model_reply';
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_opening` query
/// defined in `./src/history/read_history/sql/find_opening.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindOpeningRow {
  FindOpeningRow(kind: String, body: String)
}

/// The first event of a turn. Its batch holds the replay input of the opening.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_opening(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(FindOpeningRow), pog.QueryError) {
  let decoder = {
    use kind <- decode.field(0, decode.string)
    use body <- decode.field(1, decode.string)
    decode.success(FindOpeningRow(kind:, body:))
  }

  "-- The first event of a turn. Its batch holds the replay input of the opening.
select kind, body
from history.event
where turn_id = $1
order by sequence
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_events` query
/// defined in `./src/history/read_history/sql/list_events.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListEventsRow {
  ListEventsRow(sequence: Int, kind: String, body: String)
}

/// The full history of a turn in order.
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
    use body <- decode.field(2, decode.string)
    decode.success(ListEventsRow(sequence:, kind:, body:))
  }

  "-- The full history of a turn in order.
select sequence, kind, body
from history.event
where turn_id = $1
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_times` query
/// defined in `./src/history/read_history/sql/list_times.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListTimesRow {
  ListTimesRow(sequence: Int, created_at: Timestamp)
}

/// When each event of a turn was recorded. Squirrel has no timestamptz, so the
/// time is cast to a timestamp at UTC; the pog decoder reads a timestamp as UTC.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_times(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ListTimesRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use created_at <- decode.field(1, pog.timestamp_decoder())
    decode.success(ListTimesRow(sequence:, created_at:))
  }

  "-- When each event of a turn was recorded. Squirrel has no timestamptz, so the
-- time is cast to a timestamp at UTC; the pog decoder reads a timestamp as UTC.
select sequence, created_at at time zone 'utc' as created_at
from history.event
where turn_id = $1
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
