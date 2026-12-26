//// This module contains the code to run the sql queries defined in
//// `./src/audit/find_positions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `find_positions` query
/// defined in `./src/audit/find_positions/sql/find_positions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindPositionsRow {
  FindPositionsRow(
    turn_id: String,
    last_sequence: Int,
    final_sequence: Option(Int),
  )
}

/// How far the journal of each of these turns goes. One question for all of
/// them; a turn without events has no row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_positions(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(FindPositionsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use last_sequence <- decode.field(1, decode.int)
    use final_sequence <- decode.field(2, decode.optional(decode.int))
    decode.success(FindPositionsRow(turn_id:, last_sequence:, final_sequence:))
  }

  "-- How far the journal of each of these turns goes. One question for all of
-- them; a turn without events has no row.
select
  turn_id,
  last_sequence,
  final_sequence
from audit.turn_counter
where turn_id = any($1);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
