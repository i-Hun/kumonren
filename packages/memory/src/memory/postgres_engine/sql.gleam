//// This module contains the code to run the sql queries defined in
//// `./src/memory/postgres_engine/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `clear_vectors` query
/// defined in `./src/memory/postgres_engine/sql/clear_vectors.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn clear_vectors(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from memory.vector;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `delete_vectors` query
/// defined in `./src/memory/postgres_engine/sql/delete_vectors.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_vectors(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from memory.vector where record_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_texts` query
/// defined in `./src/memory/postgres_engine/sql/read_texts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadTextsRow {
  ReadTextsRow(record_id: String, text: String)
}

/// The texts as they are now. A record that is gone, or that has another scope
/// than its vector, is left out.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_texts(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
) -> Result(pog.Returned(ReadTextsRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    use text <- decode.field(1, decode.string)
    decode.success(ReadTextsRow(record_id:, text:))
  }

  "-- The texts as they are now. A record that is gone, or that has another scope
-- than its vector, is left out.
select record.record_id, record.text
from unnest($1::text[], $2::text[]) as wanted (record_id, scope)
join memory.record as record on record.record_id = wanted.record_id
where record.team = wanted.scope or 'person/' || record.person = wanted.scope;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_vectors` query
/// defined in `./src/memory/postgres_engine/sql/read_vectors.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadVectorsRow {
  ReadVectorsRow(record_id: String, scope: String, embedding: BitArray)
}

/// Runs the `read_vectors` query
/// defined in `./src/memory/postgres_engine/sql/read_vectors.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_vectors(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ReadVectorsRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use embedding <- decode.field(2, decode.bit_array)
    decode.success(ReadVectorsRow(record_id:, scope:, embedding:))
  }

  "select record_id, scope, embedding from memory.vector
where scope = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `upsert_vectors` query
/// defined in `./src/memory/postgres_engine/sql/upsert_vectors.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn upsert_vectors(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
  arg_3: List(BitArray),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into memory.vector (record_id, scope, embedding)
select record_id, scope, embedding
from unnest($1::text[], $2::text[], $3::bytea[]) as new (record_id, scope, embedding)
on conflict (record_id) do update
set scope = excluded.scope, embedding = excluded.embedding;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.bytea(value) }, arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
