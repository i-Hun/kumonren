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

/// A row you get from running the `last_calls` query
/// defined in `./src/history/read_history/sql/last_calls.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LastCallsRow {
  LastCallsRow(turn_id: String, sequence: Int, kind: String, body: String)
}

/// Of each of these turns the replies and results from its last model reply on.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn last_calls(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(LastCallsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    use kind <- decode.field(2, decode.string)
    use body <- decode.field(3, decode.string)
    decode.success(LastCallsRow(turn_id:, sequence:, kind:, body:))
  }

  "-- Of each of these turns the replies and results from its last model reply on.
with reply as (
  select turn_id, max(sequence) as sequence
  from history.event
  where turn_id = any($1::text[]) and kind = 'model_reply'
  group by turn_id
)
select e.turn_id, e.sequence, e.kind, e.body
from history.event e
join reply r on r.turn_id = e.turn_id and e.sequence >= r.sequence
where e.kind in ('model_reply', 'tool_result')
order by e.turn_id, e.sequence;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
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

/// A row you get from running the `list_newest` query
/// defined in `./src/history/read_history/sql/list_newest.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListNewestRow {
  ListNewestRow(sequence: Int, kind: String, body: String)
}

/// The newest summary of a turn, and its newest $2 replies with what became of
/// their calls. A long result comes without its middle. PostgreSQL cannot take
/// apart JSON with a null character, so such a row comes whole.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_newest(
  db: pog.Connection,
  turn_id: String,
  arg_2: Int,
) -> Result(pog.Returned(ListNewestRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use body <- decode.field(2, decode.string)
    decode.success(ListNewestRow(sequence:, kind:, body:))
  }

  "-- The newest summary of a turn, and its newest $2 replies with what became of
-- their calls. A long result comes without its middle. PostgreSQL cannot take
-- apart JSON with a null character, so such a row comes whole.
with summary as (
  select sequence
  from history.event
  where turn_id = $1 and kind = 'checkpoint'
    and strpos(body, '\"change\":\"summarized\"') > 0
  order by sequence desc
  limit 1
), reply as (
  select sequence
  from history.event
  where turn_id = $1 and kind = 'model_reply'
  order by sequence desc
  limit $2
)
select sequence, kind,
       case when kind = 'tool_result' and length(body) > 8000 and strpos(body, '\\u0000') = 0
            then jsonb_set(body::jsonb, '{content}', to_jsonb(
                   left(body::jsonb ->> 'content', 2000) || right(body::jsonb ->> 'content', 2000)
                 ))::text
            else body end as body
from history.event
where turn_id = $1
  and (sequence = (select sequence from summary)
       or kind in ('model_reply', 'tool_result', 'call_started', 'call_held')
       and sequence >= (select min(sequence) from reply))
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_steps` query
/// defined in `./src/history/read_history/sql/list_steps.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListStepsRow {
  ListStepsRow(turn_id: String, sequence: Int, kind: String, body: String)
}

/// What these turns did, in order: the replies of the model and what became of
/// their calls. Openings and summaries stay out, which are the long ones.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_steps(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ListStepsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    use kind <- decode.field(2, decode.string)
    use body <- decode.field(3, decode.string)
    decode.success(ListStepsRow(turn_id:, sequence:, kind:, body:))
  }

  "-- What these turns did, in order: the replies of the model and what became of
-- their calls. Openings and summaries stay out, which are the long ones.
select turn_id, sequence, kind, body
from history.event
where turn_id = any($1::text[])
  and kind in ('model_reply', 'tool_result', 'call_started', 'call_held')
order by turn_id, sequence;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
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

/// A row you get from running the `started_tools` query
/// defined in `./src/history/read_history/sql/started_tools.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type StartedToolsRow {
  StartedToolsRow(sequence: Int, kind: String, at_us: Int, body: String)
}

/// Only the last reply and changes to its calls. PostgreSQL cannot extract a
/// JSON field in the presence of a null character; let the journal decoder
/// read those rows intact. Otherwise leave the tool output in the database.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn started_tools(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(StartedToolsRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use at_us <- decode.field(2, decode.int)
    use body <- decode.field(3, decode.string)
    decode.success(StartedToolsRow(sequence:, kind:, at_us:, body:))
  }

  "-- Only the last reply and changes to its calls. PostgreSQL cannot extract a
-- JSON field in the presence of a null character; let the journal decoder
-- read those rows intact. Otherwise leave the tool output in the database.
select sequence, kind, (extract(epoch from created_at) * 1000000)::bigint as at_us,
       case when kind = 'tool_result' and strpos(body, '\\u0000') = 0
            then json_build_object('call_id', body::json -> 'call_id', 'content', '')::text
            else body end as body
from history.event
where turn_id = $1
  and kind in ('model_reply', 'call_started', 'call_held', 'tool_result')
  and sequence >= (
    select max(sequence) from history.event
    where turn_id = $1 and kind = 'model_reply'
  )
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
