//// This module contains the code to run the sql queries defined in
//// `./src/objects/keep/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `take_upload` query
/// defined in `./src/objects/keep/sql/take_upload.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeUploadRow {
  TakeUploadRow(name: String)
}

/// Takes an object out of the strays, unless its end has begun.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_upload(
  db: pog.Connection,
  name: String,
) -> Result(pog.Returned(TakeUploadRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(TakeUploadRow(name:))
  }

  "-- Takes an object out of the strays, unless its end has begun.
delete from objects.stray
where name = $1 and state = 'uploaded'
returning name;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
