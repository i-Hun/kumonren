//// This module contains the code to run the sql queries defined in
//// `./src/people/language/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `read_language` query
/// defined in `./src/people/language/sql/read_language.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadLanguageRow {
  ReadLanguageRow(language: Option(String))
}

/// A browser preference is not a choice made by the person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_language(
  db: pog.Connection,
  id: String,
) -> Result(pog.Returned(ReadLanguageRow), pog.QueryError) {
  let decoder = {
    use language <- decode.field(0, decode.optional(decode.string))
    decode.success(ReadLanguageRow(language:))
  }

  "-- A browser preference is not a choice made by the person.
select language from people.person where id = $1 and language is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `set_language` query
/// defined in `./src/people/language/sql/set_language.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_language(
  db: pog.Connection,
  arg_1: String,
  language: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update people.person set language = $2 where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(language))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
