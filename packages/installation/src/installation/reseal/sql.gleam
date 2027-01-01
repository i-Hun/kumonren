//// This module contains the code to run the sql queries defined in
//// `./src/installation/reseal/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `replace_sealed` query
/// defined in `./src/installation/reseal/sql/replace_sealed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReplaceSealedRow {
  ReplaceSealedRow(name: String)
}

/// The same value, sealed again. Not a save: the revision stays, and a save
/// meanwhile wins.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn replace_sealed(
  db: pog.Connection,
  name: String,
  value: String,
  value_1: String,
) -> Result(pog.Returned(ReplaceSealedRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(ReplaceSealedRow(name:))
  }

  "-- The same value, sealed again. Not a save: the revision stays, and a save
-- meanwhile wins.
update installation.setting set value = $3
where name = $1 and value = $2 and sealed
returning name;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.text(value))
  |> pog.parameter(pog.text(value_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sealed` query
/// defined in `./src/installation/reseal/sql/sealed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SealedRow {
  SealedRow(name: String, value: String)
}

/// Runs the `sealed` query
/// defined in `./src/installation/reseal/sql/sealed.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sealed(
  db: pog.Connection,
) -> Result(pog.Returned(SealedRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use value <- decode.field(1, decode.string)
    decode.success(SealedRow(name:, value:))
  }

  "select name, value from installation.setting where sealed order by name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
