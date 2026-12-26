//// This module contains the code to run the sql queries defined in
//// `./src/images/erase/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `erase_images` query
/// defined in `./src/images/erase/sql/erase_images.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EraseImagesRow {
  EraseImagesRow(object: String)
}

/// The images of these turns. Names the objects that nobody needs any more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_images(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(EraseImagesRow), pog.QueryError) {
  let decoder = {
    use object <- decode.field(0, decode.string)
    decode.success(EraseImagesRow(object:))
  }

  "-- The images of these turns. Names the objects that nobody needs any more.
delete from images.image
where turn_id = any($1::text[])
returning object;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
