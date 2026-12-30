//// This module contains the code to run the sql queries defined in
//// `./src/memory/add_record/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Runs the `insert_record` query
/// defined in `./src/memory/add_record/sql/insert_record.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_record(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into memory.record (record_id, person, author, text)
values ($1, $2, $2, $3)
on conflict (record_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A record that the agent of this person wrote in this turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_remembered(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A record that the agent of this person wrote in this turn.
insert into memory.record (record_id, person, author, text, turn_id, agent)
values ($1, $2, $2, $3, $4, nullif($5::text, ''))
on conflict (record_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_added` query
/// defined in `./src/memory/add_record/sql/read_added.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadAddedRow {
  ReadAddedRow(text: String, agent: Option(String))
}

/// The personal record of this person under this id, if it is theirs.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_added(
  db: pog.Connection,
  record_id: String,
  arg_2: String,
) -> Result(pog.Returned(ReadAddedRow), pog.QueryError) {
  let decoder = {
    use text <- decode.field(0, decode.string)
    use agent <- decode.field(1, decode.optional(decode.string))
    decode.success(ReadAddedRow(text:, agent:))
  }

  "-- The personal record of this person under this id, if it is theirs.
select text, agent from memory.record where record_id = $1 and person = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(record_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `was_deleted` query
/// defined in `./src/memory/add_record/sql/was_deleted.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WasDeletedRow {
  WasDeletedRow(record_id: String)
}

/// Runs the `was_deleted` query
/// defined in `./src/memory/add_record/sql/was_deleted.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn was_deleted(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(WasDeletedRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    decode.success(WasDeletedRow(record_id:))
  }

  "select record_id from memory.deleted_record where record_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
