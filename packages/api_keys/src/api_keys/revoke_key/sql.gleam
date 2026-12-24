//// This module contains the code to run the sql queries defined in
//// `./src/api_keys/revoke_key/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `revoke_keys` query
/// defined in `./src/api_keys/revoke_key/sql/revoke_keys.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RevokeKeysRow {
  RevokeKeysRow(id: String)
}

/// An empty id means every key of the owner, an empty owner too means all.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn revoke_keys(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(RevokeKeysRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(RevokeKeysRow(id:))
  }

  "-- An empty id means every key of the owner, an empty owner too means all.
update api_keys.key
set revoked_at = clock_timestamp()
where revoked_at is null
  and ($1 = '' or id = $1)
  and ($2 = '' or owner = $2)
returning id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
