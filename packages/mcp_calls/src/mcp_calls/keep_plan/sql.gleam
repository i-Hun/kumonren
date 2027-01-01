//// This module contains the code to run the sql queries defined in
//// `./src/mcp_calls/keep_plan/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `find_step` query
/// defined in `./src/mcp_calls/keep_plan/sql/find_step.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindStepRow {
  FindStepRow(
    digest: String,
    wanted: List(String),
    may_go: Bool,
    looks: Int,
    waits: Bool,
  )
}

/// One line, and whether the one before it is done. The first has none before.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_step(
  db: pog.Connection,
  step_turn_id: String,
  step_list_id: String,
  arg_3: Int,
) -> Result(pog.Returned(FindStepRow), pog.QueryError) {
  let decoder = {
    use digest <- decode.field(0, decode.string)
    use wanted <- decode.field(1, decode.list(decode.string))
    use may_go <- decode.field(2, decode.bool)
    use looks <- decode.field(3, decode.int)
    use waits <- decode.field(4, decode.bool)
    decode.success(FindStepRow(digest:, wanted:, may_go:, looks:, waits:))
  }

  "-- One line, and whether the one before it is done. The first has none before.
select
  step.digest,
  step.wanted,
  coalesce(step.number = 1 or before.done_at is not null, false) as may_go,
  step.looks,
  coalesce(step.look_at > clock_timestamp(), false) as waits
from mcp_calls.step
left join mcp_calls.step before
  on before.turn_id = step.turn_id
  and before.list_id = step.list_id
  and before.number = step.number - 1
where step.turn_id = $1 and step.list_id = $2 and step.number = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(step_turn_id))
  |> pog.parameter(pog.text(step_list_id))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_values` query
/// defined in `./src/mcp_calls/keep_plan/sql/find_values.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindValuesRow {
  FindValuesRow(number: Int, found: Option(String))
}

/// Runs the `find_values` query
/// defined in `./src/mcp_calls/keep_plan/sql/find_values.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_values(
  db: pog.Connection,
  turn_id: String,
  list_id: String,
  arg_3: List(Int),
) -> Result(pog.Returned(FindValuesRow), pog.QueryError) {
  let decoder = {
    use number <- decode.field(0, decode.int)
    use found <- decode.field(1, decode.optional(decode.string))
    decode.success(FindValuesRow(number:, found:))
  }

  "select number, found
from mcp_calls.step
where turn_id = $1 and list_id = $2 and number = any($3::integer[])
  and found is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(list_id))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The first answer stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn finish_step(
  db: pog.Connection,
  turn_id: String,
  list_id: String,
  number: Int,
  found: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The first answer stays.
update mcp_calls.step
set done_at = clock_timestamp(), found = $4
where turn_id = $1 and list_id = $2 and number = $3 and done_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(list_id))
  |> pog.parameter(pog.int(number))
  |> pog.parameter(pog.text(found))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// `wanted` holds a JSON list of places for each line.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_steps(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: List(Int),
  arg_4: List(String),
  arg_5: List(String),
  arg_6: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- `wanted` holds a JSON list of places for each line.
insert into mcp_calls.step (turn_id, list_id, number, digest, wanted, tool)
select
  $1, $2, line.number, line.digest,
  array(select jsonb_array_elements_text(line.wanted::jsonb)),
  line.tool
from unnest($3::integer[], $4::text[], $5::text[], $6::text[])
  as line (number, digest, wanted, tool);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_5))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_receipt` query
/// defined in `./src/mcp_calls/keep_plan/sql/list_receipt.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListReceiptRow {
  ListReceiptRow(result: Option(String))
}

/// The immutable receipt of an approved list, as recorded by the hub.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_receipt(
  db: pog.Connection,
  turn_id: String,
  call_id: String,
) -> Result(pog.Returned(ListReceiptRow), pog.QueryError) {
  let decoder = {
    use result <- decode.field(0, decode.optional(decode.string))
    decode.success(ListReceiptRow(result:))
  }

  "-- The immutable receipt of an approved list, as recorded by the hub.
select result
from mcp_calls.call
where turn_id = $1 and call_id = $2 and tool = 'call_tools';
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(call_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Ends one look ($4) of a line that waits. The time for all looks, $5 minutes,
/// runs from the end of the first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn look_again(
  db: pog.Connection,
  turn_id: String,
  list_id: String,
  number: Int,
  looks: Int,
  arg_5: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Ends one look ($4) of a line that waits. The time for all looks, $5 minutes,
-- runs from the end of the first.
update mcp_calls.step
set looks = looks + 1,
  look_at = clock_timestamp() + interval '1 minute',
  give_up_at = coalesce(give_up_at, clock_timestamp() + make_interval(mins => $5))
where turn_id = $1 and list_id = $2 and number = $3 and looks = $4
  and (give_up_at is null or give_up_at > clock_timestamp());
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(list_id))
  |> pog.parameter(pog.int(number))
  |> pog.parameter(pog.int(looks))
  |> pog.parameter(pog.int(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `next_look` query
/// defined in `./src/mcp_calls/keep_plan/sql/next_look.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NextLookRow {
  NextLookRow(look_at: String)
}

/// When a plan of this turn wants to look again, if that is still to come.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn next_look(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(NextLookRow), pog.QueryError) {
  let decoder = {
    use look_at <- decode.field(0, decode.string)
    decode.success(NextLookRow(look_at:))
  }

  "-- When a plan of this turn wants to look again, if that is still to come.
select
  to_char(look_at at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
    as look_at
from mcp_calls.step
where turn_id = $1 and look_at > clock_timestamp()
order by look_at
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `plan_ends` query
/// defined in `./src/mcp_calls/keep_plan/sql/plan_ends.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PlanEndsRow {
  PlanEndsRow(
    turn_id: String,
    list_id: String,
    calls: Int,
    done: Int,
    tool: String,
    stopped: String,
  )
}

/// How far each plan of these turns came, the oldest first. Lines go in order, so the
/// first one that is not done is the last that was tried.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn plan_ends(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(PlanEndsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use list_id <- decode.field(1, decode.string)
    use calls <- decode.field(2, decode.int)
    use done <- decode.field(3, decode.int)
    use tool <- decode.field(4, decode.string)
    use stopped <- decode.field(5, decode.string)
    decode.success(PlanEndsRow(
      turn_id:,
      list_id:,
      calls:,
      done:,
      tool:,
      stopped:,
    ))
  }

  "-- How far each plan of these turns came, the oldest first. Lines go in order, so the
-- first one that is not done is the last that was tried.
select
  step.turn_id,
  step.list_id,
  count(*)::integer as calls,
  count(step.done_at)::integer as done,
  coalesce(
    (array_agg(step.tool order by step.number)
      filter (where step.done_at is null))[1],
    ''
  ) as tool,
  coalesce(max(step.stopped), '') as stopped
from mcp_calls.step
where step.turn_id = any($1::text[])
group by step.turn_id, step.list_id
order by min(step.done_at), step.list_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `step_receipt` query
/// defined in `./src/mcp_calls/keep_plan/sql/step_receipt.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type StepReceiptRow {
  StepReceiptRow(list_id: String, receipt: String)
}

/// The gateway sees the canonical row id, with an extra number on later looks.
/// Keep the step visible even when its list receipt is missing: never fall back
/// to treating a plan as an independent call.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn step_receipt(
  db: pog.Connection,
  s_turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(StepReceiptRow), pog.QueryError) {
  let decoder = {
    use list_id <- decode.field(0, decode.string)
    use receipt <- decode.field(1, decode.string)
    decode.success(StepReceiptRow(list_id:, receipt:))
  }

  "-- The gateway sees the canonical row id, with an extra number on later looks.
-- Keep the step visible even when its list receipt is missing: never fall back
-- to treating a plan as an independent call.
select s.list_id, coalesce(c.result, '') as receipt
from mcp_calls.step s
left join mcp_calls.call c
  on c.turn_id = s.turn_id and c.call_id = s.list_id and c.tool = 'call_tools'
where s.turn_id = $1
  and (s.list_id || '/' || s.number = $2::text
    or (s.looks > 0 and s.list_id || '/' || s.number || '/' || s.looks = $2::text));
"
  |> pog.query
  |> pog.parameter(pog.text(s_turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The first reason stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn stop_step(
  db: pog.Connection,
  turn_id: String,
  list_id: String,
  number: Int,
  stopped: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The first reason stays.
update mcp_calls.step
set stopped = $4
where turn_id = $1 and list_id = $2 and number = $3
  and stopped is null and done_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(list_id))
  |> pog.parameter(pog.int(number))
  |> pog.parameter(pog.text(stopped))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
