//// This module contains the code to run the sql queries defined in
//// `./src/images/find_image/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_image` query
/// defined in `./src/images/find_image/sql/find_image.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindImageRow {
  FindImageRow(media_type: String, content: BitArray)
}

/// One image of a turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_image(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(FindImageRow), pog.QueryError) {
  let decoder = {
    use media_type <- decode.field(0, decode.string)
    use content <- decode.field(1, decode.bit_array)
    decode.success(FindImageRow(media_type:, content:))
  }

  "-- One image of a turn.
select media_type, content
from images.image
where turn_id = $1 and sha256 = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
