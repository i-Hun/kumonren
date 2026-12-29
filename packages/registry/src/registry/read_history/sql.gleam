//// This module contains the code to run the sql queries defined in
//// `./src/registry/read_history/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `list_moves` query
/// defined in `./src/registry/read_history/sql/list_moves.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListMovesRow {
  ListMovesRow(
    label: String,
    move: Int,
    version: Int,
    moved_by: String,
    moved_at: Timestamp,
  )
}

/// Every move of every label of one record.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_moves(
  db: pog.Connection,
  scope: String,
  kind: String,
  name: String,
  arg_4: List(String),
) -> Result(pog.Returned(ListMovesRow), pog.QueryError) {
  let decoder = {
    use label <- decode.field(0, decode.string)
    use move <- decode.field(1, decode.int)
    use version <- decode.field(2, decode.int)
    use moved_by <- decode.field(3, decode.string)
    use moved_at <- decode.field(4, pog.timestamp_decoder())
    decode.success(ListMovesRow(label:, move:, version:, moved_by:, moved_at:))
  }

  "-- Every move of every label of one record.
select
  label,
  move,
  version,
  moved_by,
  moved_at at time zone 'utc' as moved_at
from registry.resource_label
where scope = $1 and kind = $2 and name = $3 and scope = any($4)
order by label, move;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
