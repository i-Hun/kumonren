//// This module contains the code to run the sql queries defined in
//// `./src/registry/move_label/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// One row is both the new place of the label and the record of the move.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_move(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: Int,
  arg_6: Int,
  arg_7: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- One row is both the new place of the label and the record of the move.
insert into registry.resource_label (
  scope,
  kind,
  name,
  label,
  move,
  version,
  moved_by
)
values ($1, $2, $3, $4, $5, $6, $7);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.parameter(pog.int(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `last_move` query
/// defined in `./src/registry/move_label/sql/last_move.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LastMoveRow {
  LastMoveRow(move: Int, version: Int, moved_by: String)
}

/// Where the label points now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn last_move(
  db: pog.Connection,
  scope: String,
  kind: String,
  name: String,
  label: String,
) -> Result(pog.Returned(LastMoveRow), pog.QueryError) {
  let decoder = {
    use move <- decode.field(0, decode.int)
    use version <- decode.field(1, decode.int)
    use moved_by <- decode.field(2, decode.string)
    decode.success(LastMoveRow(move:, version:, moved_by:))
  }

  "-- Where the label points now.
select move, version, moved_by
from registry.resource_label
where scope = $1 and kind = $2 and name = $3 and label = $4
order by move desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.text(label))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
