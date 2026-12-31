//// This module contains the code to run the sql queries defined in
//// `./src/autonomy/erase/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `erase_person` query
/// defined in `./src/autonomy/erase/sql/erase_person.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_person(
  db: pog.Connection,
  person: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with changes as (
  delete from autonomy.change where person = $1
), conversations as (
  delete from autonomy.conversation where person = $1
), differences as (
  delete from autonomy.difference where person = $1
), tools as (
  delete from autonomy.tool_rule where person = $1
), ceilings as (
  delete from autonomy.ceiling where board = 'person/' || $1
)
delete from autonomy.person where person = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `erase_sessions` query
/// defined in `./src/autonomy/erase/sql/erase_sessions.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_sessions(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with changes as (
  delete from autonomy.change where session_id = any($1::text[])
)
delete from autonomy.conversation where session_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
