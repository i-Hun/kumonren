//// This module contains the code to run the sql queries defined in
//// `./test/memory/database/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `count_text` query
/// defined in `./test/memory/database/sql/count_text.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountTextRow {
  CountTextRow(found: Int)
}

/// Runs the `count_text` query
/// defined in `./test/memory/database/sql/count_text.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_text(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(CountTextRow), pog.QueryError) {
  let decoder = {
    use found <- decode.field(0, decode.int)
    decode.success(CountTextRow(found:))
  }

  "select count(*)::int as found from memory.record where text = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `count_vectors` query
/// defined in `./test/memory/database/sql/count_vectors.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountVectorsRow {
  CountVectorsRow(vectors: Int)
}

/// Runs the `count_vectors` query
/// defined in `./test/memory/database/sql/count_vectors.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_vectors(
  db: pog.Connection,
) -> Result(pog.Returned(CountVectorsRow), pog.QueryError) {
  let decoder = {
    use vectors <- decode.field(0, decode.int)
    decode.success(CountVectorsRow(vectors:))
  }

  "select count(*) as vectors from memory.vector;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `every_record` query
/// defined in `./test/memory/database/sql/every_record.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EveryRecordRow {
  EveryRecordRow(record_id: String)
}

/// Runs the `every_record` query
/// defined in `./test/memory/database/sql/every_record.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn every_record(
  db: pog.Connection,
) -> Result(pog.Returned(EveryRecordRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    decode.success(EveryRecordRow(record_id:))
  }

  "select record_id from memory.record;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `expire_lease` query
/// defined in `./test/memory/database/sql/expire_lease.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn expire_lease(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update memory.index_state
set lease_until = clock_timestamp() - interval '1 second'
where lease_until is not null;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_change` query
/// defined in `./test/memory/database/sql/hold_change.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldChangeRow {
  HoldChangeRow(record_id: String)
}

/// Holds the entry of this record: a change of the record waits for it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_change(
  db: pog.Connection,
  record_id: String,
) -> Result(pog.Returned(HoldChangeRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    decode.success(HoldChangeRow(record_id:))
  }

  "-- Holds the entry of this record: a change of the record waits for it.
select record_id from memory.index_change where record_id = $1 for update;
"
  |> pog.query
  |> pog.parameter(pog.text(record_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting_changes` query
/// defined in `./test/memory/database/sql/waiting_changes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingChangesRow {
  WaitingChangesRow(record_id: String, version: Int, refused: Bool)
}

/// Runs the `waiting_changes` query
/// defined in `./test/memory/database/sql/waiting_changes.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_changes(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(WaitingChangesRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    use version <- decode.field(1, decode.int)
    use refused <- decode.field(2, decode.bool)
    decode.success(WaitingChangesRow(record_id:, version:, refused:))
  }

  "select record_id, version, refused from memory.index_change
where record_id = any($1::text[])
order by version;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
