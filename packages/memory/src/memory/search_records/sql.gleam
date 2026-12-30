//// This module contains the code to run the sql queries defined in
//// `./src/memory/search_records/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `read_by_words` query
/// defined in `./src/memory/search_records/sql/read_by_words.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadByWordsRow {
  ReadByWordsRow(
    record_id: String,
    person: Option(String),
    team: Option(String),
    author: String,
    source_id: Option(String),
    turn_id: Option(String),
    agent: Option(String),
    text: String,
    created_at: Timestamp,
    updated_at: Timestamp,
  )
}

/// The records that share a word with the question ($2), as the column `words`
/// keeps them, the best first: a word that few of the visible records hold counts
/// more. With $3 the other records follow, the last changed first. No join of two
/// long lists: the time must not depend on what the planner knows of the table.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_by_words(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: String,
  arg_3: Bool,
  arg_4: Int,
) -> Result(pog.Returned(ReadByWordsRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    use person <- decode.field(1, decode.optional(decode.string))
    use team <- decode.field(2, decode.optional(decode.string))
    use author <- decode.field(3, decode.string)
    use source_id <- decode.field(4, decode.optional(decode.string))
    use turn_id <- decode.field(5, decode.optional(decode.string))
    use agent <- decode.field(6, decode.optional(decode.string))
    use text <- decode.field(7, decode.string)
    use created_at <- decode.field(8, pog.timestamp_decoder())
    use updated_at <- decode.field(9, pog.timestamp_decoder())
    decode.success(ReadByWordsRow(
      record_id:,
      person:,
      team:,
      author:,
      source_id:,
      turn_id:,
      agent:,
      text:,
      created_at:,
      updated_at:,
    ))
  }

  "-- The records that share a word with the question ($2), as the column `words`
-- keeps them, the best first: a word that few of the visible records hold counts
-- more. With $3 the other records follow, the last changed first. No join of two
-- long lists: the time must not depend on what the planner knows of the table.
with asked as materialized (
  select tsvector_to_array(to_tsvector('pg_catalog.russian', $2)) as words
), visible as materialized (
  select r.record_id, r.updated_at,
    array(
      select word from unnest(r.words) as word where word = any(asked.words)
    ) as shared
  from memory.record r cross join asked
  where r.scope = any($1::text[])
), weighed as materialized (
  select word, ln(1 + (select count(*) from visible)::float8 / count(*)) as weight
  from visible cross join unnest(visible.shared) as word
  group by word
), best as materialized (
  select v.record_id, v.updated_at,
    (select sum(weight) from weighed where word = any(v.shared)) as score
  from visible v
  where $3::boolean or cardinality(v.shared) > 0
  order by score desc nulls last, v.updated_at desc, v.record_id
  limit $4
)
select r.record_id, r.person, r.team, r.author, r.source_id, r.turn_id, r.agent, r.text,
  r.created_at at time zone 'utc' as created_at,
  r.updated_at at time zone 'utc' as updated_at
from best join memory.record r on r.record_id = best.record_id
order by best.score desc nulls last, best.updated_at desc, best.record_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.bool(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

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
  and agent is null and scope = any($2::text[]);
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
