//// This module contains the code to run the sql queries defined in
//// `./src/memory/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `lock_own` query
/// defined in `./src/memory/sql/lock_own.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockOwnRow {
  LockOwnRow(author: String, text: String)
}

/// Runs the `lock_own` query
/// defined in `./src/memory/sql/lock_own.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_own(
  db: pog.Connection,
  record_id: String,
  person: String,
) -> Result(pog.Returned(LockOwnRow), pog.QueryError) {
  let decoder = {
    use author <- decode.field(0, decode.string)
    use text <- decode.field(1, decode.string)
    decode.success(LockOwnRow(author:, text:))
  }

  "select author, text
from memory.record
where record_id = $1 and person = $2
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(record_id))
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_team` query
/// defined in `./src/memory/sql/lock_team.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockTeamRow {
  LockTeamRow(author: String, text: String)
}

/// Runs the `lock_team` query
/// defined in `./src/memory/sql/lock_team.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_team(
  db: pog.Connection,
  record_id: String,
  team: String,
) -> Result(pog.Returned(LockTeamRow), pog.QueryError) {
  let decoder = {
    use author <- decode.field(0, decode.string)
    use text <- decode.field(1, decode.string)
    decode.success(LockTeamRow(author:, text:))
  }

  "select author, text
from memory.record
where record_id = $1 and team = $2
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(record_id))
  |> pog.parameter(pog.text(team))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The entry of this record in the index is out of date. `default` is the next
/// version, taken when the row is held.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_changed(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The entry of this record in the index is out of date. `default` is the next
-- version, taken when the row is held.
insert into memory.index_change (record_id) values ($1)
on conflict (record_id) do update set version = default, refused = false;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
