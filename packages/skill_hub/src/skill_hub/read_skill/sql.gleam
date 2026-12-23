//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/read_skill/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_card` query
/// defined in `./src/skill_hub/read_skill/sql/find_card.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindCardRow {
  FindCardRow(name: String, description: String)
}

/// The card of a text that passed the check.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_card(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindCardRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use description <- decode.field(1, decode.string)
    decode.success(FindCardRow(name:, description:))
  }

  "-- The card of a text that passed the check.
select name, description
from skill_hub.card
where sha256 = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
