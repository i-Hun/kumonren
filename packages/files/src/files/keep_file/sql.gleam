//// This module contains the code to run the sql queries defined in
//// `./src/files/keep_file/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Adds a file. An empty turn means that the person attached it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_file(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: BitArray,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Adds a file. An empty turn means that the person attached it.
insert into files.file (session_id, file_id, person_id, turn_id, name, content)
values ($1, $2, $3, nullif($4::text, ''), $5, $6);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.bytea(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `count_file` query
/// defined in `./src/files/keep_file/sql/count_file.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountFileRow {
  CountFileRow(found: Int)
}

/// Whether the conversation has this file.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_file(
  db: pog.Connection,
  session_id: String,
  arg_2: String,
) -> Result(pog.Returned(CountFileRow), pog.QueryError) {
  let decoder = {
    use found <- decode.field(0, decode.int)
    decode.success(CountFileRow(found:))
  }

  "-- Whether the conversation has this file.
select count(*) as found
from files.file
where session_id = $1 and file_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_person` query
/// defined in `./src/files/keep_file/sql/lock_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockPersonRow {
  LockPersonRow(locked: Int)
}

/// One new file of a person at a time, or two could pass the limit together.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_person(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockPersonRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.int)
    decode.success(LockPersonRow(locked:))
  }

  "-- One new file of a person at a time, or two could pass the limit together.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('files.person:' || $1::text, 0));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sum_bytes` query
/// defined in `./src/files/keep_file/sql/sum_bytes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SumBytesRow {
  SumBytesRow(bytes: Int)
}

/// The bytes that a person keeps in all conversations. The size is known
/// without reading the content.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sum_bytes(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(SumBytesRow), pog.QueryError) {
  let decoder = {
    use bytes <- decode.field(0, decode.int)
    decode.success(SumBytesRow(bytes:))
  }

  "-- The bytes that a person keeps in all conversations. The size is known
-- without reading the content.
select coalesce(sum(octet_length(content)), 0)::bigint as bytes
from files.file
where person_id = $1 and session_id = person_id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
