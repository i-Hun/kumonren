//// This module contains the code to run the sql queries defined in
//// `./src/memory/share_record/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The caller holds the source. A team that has a copy of it gets no second one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn copy_record(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  record_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The caller holds the source. A team that has a copy of it gets no second one.
insert into memory.record (record_id, team, author, source_id, text)
select $1, $2, author, record_id, text
from memory.record
where record_id = $3
on conflict (team, source_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(record_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_copy` query
/// defined in `./src/memory/share_record/sql/find_copy.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindCopyRow {
  FindCopyRow(record_id: String)
}

/// Runs the `find_copy` query
/// defined in `./src/memory/share_record/sql/find_copy.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_copy(
  db: pog.Connection,
  team: String,
  arg_2: String,
) -> Result(pog.Returned(FindCopyRow), pog.QueryError) {
  let decoder = {
    use record_id <- decode.field(0, decode.string)
    decode.success(FindCopyRow(record_id:))
  }

  "select record_id from memory.record where team = $1 and source_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(team))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
