//// This module contains the code to run the sql queries defined in
//// `./src/audit/find_actions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `find_actions` query
/// defined in `./src/audit/find_actions/sql/find_actions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindActionsRow {
  FindActionsRow(
    id: Int,
    actor: String,
    on_behalf_of: String,
    name: String,
    target: String,
    outcome: String,
    facts: String,
    created_at: Timestamp,
  )
}

/// The newest entries first. An empty text filters nothing. The times are in
/// seconds since 1970, because squirrel has no timestamptz.
/// An entry is of a team by its target or its fact `board` or `team`, or else by
/// the conversations of the team: the targets given for them, and their turns.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_actions(
  db: pog.Connection,
  arg_1: Int,
  arg_2: String,
  arg_3: String,
  arg_4: Float,
  arg_5: Float,
  target: String,
  arg_7: List(String),
  arg_8: List(String),
  arg_9: Int,
) -> Result(pog.Returned(FindActionsRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    use actor <- decode.field(1, decode.string)
    use on_behalf_of <- decode.field(2, decode.string)
    use name <- decode.field(3, decode.string)
    use target <- decode.field(4, decode.string)
    use outcome <- decode.field(5, decode.string)
    use facts <- decode.field(6, decode.string)
    use created_at <- decode.field(7, pog.timestamp_decoder())
    decode.success(FindActionsRow(
      id:,
      actor:,
      on_behalf_of:,
      name:,
      target:,
      outcome:,
      facts:,
      created_at:,
    ))
  }

  "-- The newest entries first. An empty text filters nothing. The times are in
-- seconds since 1970, because squirrel has no timestamptz.
-- An entry is of a team by its target or its fact `board` or `team`, or else by
-- the conversations of the team: the targets given for them, and their turns.
with turns as (
  select turn_id
  from audit.event
  where kind = 'turn.opened' and facts ->> 'session_id' = any($8::text[])
)
select
  id,
  actor,
  coalesce(on_behalf_of, '') as on_behalf_of,
  name,
  target,
  outcome,
  facts,
  created_at at time zone 'utc' as created_at
from audit.action
where id < $1
  and ($2 = '' or actor = 'person/' || $2 or on_behalf_of = $2)
  and ($3 = '' or name = $3)
  and created_at >= to_timestamp($4)
  and created_at < to_timestamp($5)
  and (
    $6 = ''
    or target = $6
    or facts ->> 'board' = $6
    or facts ->> 'team' = $6
    or target = any($7::text[])
    or target in (select 'turn/' || turn_id from turns)
    or facts ->> 'turn_id' in (select turn_id from turns)
  )
order by id desc
limit $9;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.float(arg_4))
  |> pog.parameter(pog.float(arg_5))
  |> pog.parameter(pog.text(target))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_7))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_8))
  |> pog.parameter(pog.int(arg_9))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
