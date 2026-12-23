//// This module contains the code to run the sql queries defined in
//// `./src/rights/create_team/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A second team with this name writes nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_scope(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A second team with this name writes nothing.
insert into rights.scope (scope, created_by)
values ($1, $2)
on conflict (scope) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_creator` query
/// defined in `./src/rights/create_team/sql/read_creator.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadCreatorRow {
  ReadCreatorRow(created_by: String)
}

/// Who created this scope.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_creator(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(ReadCreatorRow), pog.QueryError) {
  let decoder = {
    use created_by <- decode.field(0, decode.string)
    decode.success(ReadCreatorRow(created_by:))
  }

  "-- Who created this scope.
select created_by from rights.scope where scope = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
