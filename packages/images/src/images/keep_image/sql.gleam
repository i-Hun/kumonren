//// This module contains the code to run the sql queries defined in
//// `./src/images/keep_image/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Adds an image to a turn that the caller has locked.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_image(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: BitArray,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Adds an image to a turn that the caller has locked.
insert into images.image (turn_id, sha256, media_type, content)
values ($1, $2, $3, $4);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.bytea(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_names` query
/// defined in `./src/images/keep_image/sql/list_names.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListNamesRow {
  ListNamesRow(sha256: String)
}

/// The names of the images of a turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_names(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ListNamesRow), pog.QueryError) {
  let decoder = {
    use sha256 <- decode.field(0, decode.string)
    decode.success(ListNamesRow(sha256:))
  }

  "-- The names of the images of a turn.
select sha256
from images.image
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
