//// This module contains the code to run the sql queries defined in
//// `./src/files/erase/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `erase_card_files` query
/// defined in `./src/files/erase/sql/erase_card_files.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EraseCardFilesRow {
  EraseCardFilesRow(object: String)
}

/// The files that a person gave to cards, and their copies in conversations. A
/// copy keeps the id, which no file of another person has.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_card_files(
  db: pog.Connection,
  person_id: String,
) -> Result(pog.Returned(EraseCardFilesRow), pog.QueryError) {
  let decoder = {
    use object <- decode.field(0, decode.string)
    decode.success(EraseCardFilesRow(object:))
  }

  "-- The files that a person gave to cards, and their copies in conversations. A
-- copy keeps the id, which no file of another person has.
delete from files.file
where file_id in (
  select file_id from files.file
  where person_id = $1 and session_id like 'card/%'
)
returning object;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `erase_files` query
/// defined in `./src/files/erase/sql/erase_files.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EraseFilesRow {
  EraseFilesRow(object: String)
}

/// The files of these conversations. Names the objects that nobody needs any more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_files(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(EraseFilesRow), pog.QueryError) {
  let decoder = {
    use object <- decode.field(0, decode.string)
    decode.success(EraseFilesRow(object:))
  }

  "-- The files of these conversations. Names the objects that nobody needs any more.
delete from files.file
where session_id = any($1::text[])
returning object;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `file_ages` query
/// defined in `./src/files/erase/sql/file_ages.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FileAgesRow {
  FileAgesRow(session_id: String, quiet: Bool)
}

/// Every conversation with files, and whether the newest is this many days old.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn file_ages(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(FileAgesRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use quiet <- decode.field(1, decode.bool)
    decode.success(FileAgesRow(session_id:, quiet:))
  }

  "-- Every conversation with files, and whether the newest is this many days old.
select
  session_id,
  max(created_at) < clock_timestamp() - $1::int * interval '1 day' as quiet
from files.file
-- The files of cards are not a conversation.
group by session_id
having session_id not like 'card/%'
order by session_id;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
