//// This module contains the code to run the sql queries defined in
//// `./src/memory/search_records/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `read_found` query
/// defined in `./src/memory/search_records/sql/read_found.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadFoundRow {
  ReadFoundRow(
    record_id: String,
    person: Option(String),
    team: Option(String),
    author: String,
    source_id: Option(String),
    turn_id: Option(String),
    text: String,
    created_at: Timestamp,
    updated_at: Timestamp,
  )
}

/// Runs the `read_found` query
/// defined in `./src/memory/search_records/sql/read_found.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_found(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
) -> Result(pog.Returned(ReadFoundRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    use person <- decode.field(1, decode.optional(decode.string))
    use team <- decode.field(2, decode.optional(decode.string))
    use author <- decode.field(3, decode.string)
    use source_id <- decode.field(4, decode.optional(decode.string))
    use turn_id <- decode.field(5, decode.optional(decode.string))
    use text <- decode.field(6, decode.string)
    use created_at <- decode.field(7, pog.timestamp_decoder())
    use updated_at <- decode.field(8, pog.timestamp_decoder())
    decode.success(ReadFoundRow(
      record_id:,
      person:,
      team:,
      author:,
      source_id:,
      turn_id:,
      text:,
      created_at:,
      updated_at:,
    ))
  }

  "select record_id, person, team, author, source_id, turn_id, text,
  created_at at time zone 'utc' as created_at,
  updated_at at time zone 'utc' as updated_at
from memory.record
where record_id = any($1::text[])
  and coalesce(team, 'person/' || person) = any($2::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_state` query
/// defined in `./src/memory/search_records/sql/read_state.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadStateRow {
  ReadStateRow(engine: Option(String), stage: String)
}

/// Runs the `read_state` query
/// defined in `./src/memory/search_records/sql/read_state.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_state(
  db: pog.Connection,
) -> Result(pog.Returned(ReadStateRow), pog.QueryError) {
  let decoder = {
    use engine <- decode.field(0, decode.optional(decode.string))
    use stage <- decode.field(1, decode.string)
    decode.success(ReadStateRow(engine:, stage:))
  }

  "select engine, stage from memory.index_state;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
