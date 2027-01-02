//// This module contains the code to run the sql queries defined in
//// `./src/history/turn_calls/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `call_texts` query
/// defined in `./src/history/turn_calls/sql/call_texts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CallTextsRow {
  CallTextsRow(
    reply: Int,
    place: Int,
    name: String,
    arguments: String,
    characters: Int,
  )
}

/// The name and the arguments of each call of these replies of a turn, cut to a
/// number of characters, and how many the arguments have.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn call_texts(
  db: pog.Connection,
  arg_1: String,
  arg_2: List(Int),
  arg_3: Int,
) -> Result(pog.Returned(CallTextsRow), pog.QueryError) {
  let decoder = {
    use reply <- decode.field(0, decode.int)
    use place <- decode.field(1, decode.int)
    use name <- decode.field(2, decode.string)
    use arguments <- decode.field(3, decode.string)
    use characters <- decode.field(4, decode.int)
    decode.success(CallTextsRow(reply:, place:, name:, arguments:, characters:))
  }

  "-- The name and the arguments of each call of these replies of a turn, cut to a
-- number of characters, and how many the arguments have.
select e.sequence as reply, c.place,
  left(c.item ->> 'name', $3) as name,
  left(c.item ->> 'arguments', $3) as arguments,
  length(c.item ->> 'arguments') as characters
from history.event e
cross join lateral json_array_elements(
  replace(replace(replace(e.body, '\\\\', chr(1)), '\\u0000', '\\ufffd'), chr(1), '\\\\')::json -> 'tool_calls'
) with ordinality as c(item, place)
where e.turn_id = $1 and e.sequence = any($2::bigint[]) and e.kind = 'model_reply'
order by e.sequence, c.place;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `calls_with_result` query
/// defined in `./src/history/turn_calls/sql/calls_with_result.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CallsWithResultRow {
  CallsWithResultRow(turn_id: String, arguments: String)
}

/// The arguments, in full, of the calls of one tool in these turns that were
/// answered with this text before the next reply. The first condition on a reply
/// only spares the reading of the others.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn calls_with_result(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(CallsWithResultRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use arguments <- decode.field(1, decode.string)
    decode.success(CallsWithResultRow(turn_id:, arguments:))
  }

  "-- The arguments, in full, of the calls of one tool in these turns that were
-- answered with this text before the next reply. The first condition on a reply
-- only spares the reading of the others.
with reply as materialized (
  select turn_id, sequence, body,
    lead(sequence, 1, 9223372036854775807)
      over (partition by turn_id order by sequence) as next
  from history.event
  where turn_id = any($1::text[]) and kind = 'model_reply'
),
call as materialized (
  select r.turn_id, r.sequence, r.next, c.place, c.item ->> 'id' as id,
    c.item ->> 'arguments' as arguments
  from reply r
  cross join lateral json_array_elements(
    replace(replace(replace(r.body, '\\\\', chr(1)), '\\u0000', '\\ufffd'), chr(1), '\\\\')::json -> 'tool_calls'
  ) with ordinality as c(item, place)
  where strpos(r.body, '\"' || $2::text || '\"') > 0 and c.item ->> 'name' = $2
)
select c.turn_id, c.arguments
from call c
where exists (
  select 1
  from history.event e
  cross join lateral (select replace(replace(replace(e.body, '\\\\', chr(1)), '\\u0000', '\\ufffd'), chr(1), '\\\\')::json as body) m
  where e.turn_id = c.turn_id and e.sequence > c.sequence and e.sequence < c.next
    and e.kind = 'tool_result'
    and m.body ->> 'call_id' = c.id and m.body ->> 'content' = $3
)
order by c.turn_id, c.sequence, c.place;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `count_calls` query
/// defined in `./src/history/turn_calls/sql/count_calls.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountCallsRow {
  CountCallsRow(turn_id: String, calls: Int)
}

/// How many tools the model called in each of these turns.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_calls(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(CountCallsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use calls <- decode.field(1, decode.int)
    decode.success(CountCallsRow(turn_id:, calls:))
  }

  "-- How many tools the model called in each of these turns.
select turn_id,
  sum(json_array_length(replace(replace(replace(body, '\\\\', chr(1)), '\\u0000', '\\ufffd'), chr(1), '\\\\')::json -> 'tool_calls'))::bigint
    as calls
from history.event
where turn_id = any($1::text[]) and kind = 'model_reply'
group by turn_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_calls` query
/// defined in `./src/history/turn_calls/sql/list_calls.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListCallsRow {
  ListCallsRow(number: Int, reply: Int, place: Int, mark: String, changed: Int)
}

/// Every tool call of a turn in order, without its texts: the number of its
/// reply among the replies, where the reply is, its place there and what the
/// journal says of it before the next reply. The first result counts, without
/// one the last mark.
///
/// PostgreSQL cannot open a JSON text with a null character, so each query here
/// reads U+FFFD in its place. The pairs of backslashes are out of the way then: a
/// text may spell the six characters of the escape.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_calls(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ListCallsRow), pog.QueryError) {
  let decoder = {
    use number <- decode.field(0, decode.int)
    use reply <- decode.field(1, decode.int)
    use place <- decode.field(2, decode.int)
    use mark <- decode.field(3, decode.string)
    use changed <- decode.field(4, decode.int)
    decode.success(ListCallsRow(number:, reply:, place:, mark:, changed:))
  }

  "-- Every tool call of a turn in order, without its texts: the number of its
-- reply among the replies, where the reply is, its place there and what the
-- journal says of it before the next reply. The first result counts, without
-- one the last mark.
--
-- PostgreSQL cannot open a JSON text with a null character, so each query here
-- reads U+FFFD in its place. The pairs of backslashes are out of the way then: a
-- text may spell the six characters of the escape.
with event as materialized (
  select sequence, kind,
    case when kind = 'model_reply'
         then replace(replace(replace(body, '\\\\', chr(1)), '\\u0000', '\\ufffd'), chr(1), '\\\\')::json -> 'tool_calls' end as calls,
    case when kind <> 'model_reply'
         then replace(replace(replace(body, '\\\\', chr(1)), '\\u0000', '\\ufffd'), chr(1), '\\\\')::json ->> 'call_id' end as call_id,
    count(*) filter (where kind = 'model_reply') over (order by sequence) as number
  from history.event
  where turn_id = $1
    and kind in ('model_reply', 'tool_result', 'call_started', 'call_held')
),
call as (
  select e.number, e.sequence, c.place, c.item ->> 'id' as id
  from event e
  cross join lateral json_array_elements(e.calls) with ordinality as c(item, place)
  where e.kind = 'model_reply'
)
select distinct on (c.number, c.place)
  c.number, c.sequence as reply, c.place,
  coalesce(m.kind, '') as mark,
  coalesce(m.sequence, c.sequence) as changed
from call c
left join event m
  on m.number = c.number and m.call_id = c.id
order by c.number, c.place, (m.kind = 'tool_result') desc nulls last,
  case when m.kind = 'tool_result' then m.sequence else -m.sequence end;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `result_texts` query
/// defined in `./src/history/turn_calls/sql/result_texts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ResultTextsRow {
  ResultTextsRow(sequence: Int, content: String, characters: Int)
}

/// These results of a turn, cut to a number of characters, and how many they have.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn result_texts(
  db: pog.Connection,
  arg_1: String,
  arg_2: List(Int),
  arg_3: Int,
) -> Result(pog.Returned(ResultTextsRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use content <- decode.field(1, decode.string)
    use characters <- decode.field(2, decode.int)
    decode.success(ResultTextsRow(sequence:, content:, characters:))
  }

  "-- These results of a turn, cut to a number of characters, and how many they have.
select e.sequence, left(r.content, $3) as content, length(r.content) as characters
from history.event e
cross join lateral (
  select replace(replace(replace(e.body, '\\\\', chr(1)), '\\u0000', '\\ufffd'), chr(1), '\\\\')::json ->> 'content' as content
) r
where e.turn_id = $1 and e.sequence = any($2::bigint[]) and e.kind = 'tool_result'
order by e.sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
