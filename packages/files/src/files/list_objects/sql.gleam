//// This module contains the code to run the sql queries defined in
//// `./src/files/list_objects/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_objects` query
/// defined in `./src/files/list_objects/sql/list_objects.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListObjectsRow {
  ListObjectsRow(object: String)
}

/// The objects of all files.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_objects(
  db: pog.Connection,
) -> Result(pog.Returned(ListObjectsRow), pog.QueryError) {
  let decoder = {
    use object <- decode.field(0, decode.string)
    decode.success(ListObjectsRow(object:))
  }

  "-- The objects of all files.
select object
from files.file
order by object;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
