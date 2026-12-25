//// This module contains the code to run the sql queries defined in
//// `./src/images/forget_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `delete_images` query
/// defined in `./src/images/forget_turn/sql/delete_images.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DeleteImagesRow {
  DeleteImagesRow(object: String)
}

/// Deletes the images of a turn and names the objects that nobody needs any more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_images(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(DeleteImagesRow), pog.QueryError) {
  let decoder = {
    use object <- decode.field(0, decode.string)
    decode.success(DeleteImagesRow(object:))
  }

  "-- Deletes the images of a turn and names the objects that nobody needs any more.
delete from images.image
where turn_id = $1
returning object;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
