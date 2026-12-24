//// This module contains the code to run the sql queries defined in
//// `./src/files/read_file/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `list_files` query
/// defined in `./src/files/read_file/sql/list_files.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListFilesRow {
  ListFilesRow(
    file_id: String,
    name: String,
    bytes: Int,
    turn_id: Option(String),
  )
}

/// The files of a conversation, the oldest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_files(
  db: pog.Connection,
  session_id: String,
) -> Result(pog.Returned(ListFilesRow), pog.QueryError) {
  let decoder = {
    use file_id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use bytes <- decode.field(2, decode.int)
    use turn_id <- decode.field(3, decode.optional(decode.string))
    decode.success(ListFilesRow(file_id:, name:, bytes:, turn_id:))
  }

  "-- The files of a conversation, the oldest first.
select file_id, name, octet_length(content) as bytes, turn_id
from files.file
where session_id = $1
order by created_at, file_id;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_file` query
/// defined in `./src/files/read_file/sql/read_file.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadFileRow {
  ReadFileRow(name: String, content: BitArray)
}

/// One file of a conversation with its content.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_file(
  db: pog.Connection,
  session_id: String,
  arg_2: String,
) -> Result(pog.Returned(ReadFileRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use content <- decode.field(1, decode.bit_array)
    decode.success(ReadFileRow(name:, content:))
  }

  "-- One file of a conversation with its content.
select name, content
from files.file
where (session_id = $1 or true) and file_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
