//// This module contains the code to run the sql queries defined in
//// `./src/files/remove_file/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `remove_file` query
/// defined in `./src/files/remove_file/sql/remove_file.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RemoveFileRow {
  RemoveFileRow(object: String)
}

/// Deletes a file and names the object that nobody needs any more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove_file(
  db: pog.Connection,
  session_id: String,
  file_id: String,
) -> Result(pog.Returned(RemoveFileRow), pog.QueryError) {
  let decoder = {
    use object <- decode.field(0, decode.string)
    decode.success(RemoveFileRow(object:))
  }

  "-- Deletes a file and names the object that nobody needs any more.
delete from files.file
where session_id = $1 and file_id = $2
returning object;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(file_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
