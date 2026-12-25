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
  FindStepRow(digest: String, wanted: List(String), may_go: Bool)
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
    decode.success(FindStepRow(digest:, wanted:, may_go:))
  }

  "-- One line, and whether the one before it is done. The first has none before.
select
  step.digest,
  step.wanted,
  coalesce(step.number = 1 or before.done_at is not null, false) as may_go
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
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- `wanted` holds a JSON list of places for each line.
insert into mcp_calls.step (turn_id, list_id, number, digest, wanted)
select
  $1, $2, line.number, line.digest,
  array(select jsonb_array_elements_text(line.wanted::jsonb))
from unnest($3::integer[], $4::text[], $5::text[])
  as line (number, digest, wanted);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
