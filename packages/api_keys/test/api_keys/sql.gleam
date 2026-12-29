//// This module contains the code to run the sql queries defined in
//// `./test/api_keys/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// As if the key were so many seconds older, its last request too.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_key(
  db: pog.Connection,
  arg_1: String,
  arg_2: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- As if the key were so many seconds older, its last request too.
update api_keys.program_key
set
  expires_at = expires_at - make_interval(secs => $2),
  used_at = used_at - make_interval(secs => $2)
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// As if the last requests of an owner had come a minute earlier.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_minute(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- As if the last requests of an owner had come a minute earlier.
update api_keys.owner_minute
set minute = minute - interval '1 minute'
where owner = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_row` query
/// defined in `./test/api_keys/sql/read_row.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadRowRow {
  ReadRowRow(content: String)
}

/// Everything that the table has about a key.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_row(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadRowRow), pog.QueryError) {
  let decoder = {
    use content <- decode.field(0, decode.string)
    decode.success(ReadRowRow(content:))
  }

  "-- Everything that the table has about a key.
select row_to_json(k)::text as content
from api_keys.program_key k
where k.id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
