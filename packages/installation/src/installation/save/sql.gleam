//// This module contains the code to run the sql queries defined in
//// `./src/installation/save/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `write` query
/// defined in `./src/installation/save/sql/write.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WriteRow {
  WriteRow(revision: Int)
}

/// Drops the replaced names that get no value, stores the others and counts the
/// save, all in one statement.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn write(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
  arg_3: List(String),
  arg_4: List(Bool),
) -> Result(pog.Returned(WriteRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    decode.success(WriteRow(revision:))
  }

  "-- Drops the replaced names that get no value, stores the others and counts the
-- save, all in one statement.
with removed as (
  delete from installation.setting
  where name = any($1::text[]) and name <> all($2::text[])
), written as (
  insert into installation.setting (name, value, sealed)
  select * from unnest($2::text[], $3::text[], $4::boolean[])
  on conflict (name) do update set value = excluded.value, sealed = excluded.sealed
)
update installation.state set revision = revision + 1
returning revision;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.bool(value) }, arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
