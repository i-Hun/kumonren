//// This module contains the code to run the sql queries defined in
//// `./src/api_keys/create_key/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `insert_key` query
/// defined in `./src/api_keys/create_key/sql/insert_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type InsertKeyRow {
  InsertKeyRow(
    id: String,
    owner: String,
    name: String,
    access: String,
    created_by: String,
    created_at: Int,
    expires_at: Int,
    live: Bool,
  )
}

/// Runs the `insert_key` query
/// defined in `./src/api_keys/create_key/sql/insert_key.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_key(
  db: pog.Connection,
  arg_1: String,
  arg_2: BitArray,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: Int,
) -> Result(pog.Returned(InsertKeyRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use owner <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use access <- decode.field(3, decode.string)
    use created_by <- decode.field(4, decode.string)
    use created_at <- decode.field(5, decode.int)
    use expires_at <- decode.field(6, decode.int)
    use live <- decode.field(7, decode.bool)
    decode.success(InsertKeyRow(
      id:,
      owner:,
      name:,
      access:,
      created_by:,
      created_at:,
      expires_at:,
      live:,
    ))
  }

  "insert into api_keys.key (id, digest, owner, name, access, created_by, expires_at)
values ($1, $2, $3, $4, $5, $6, clock_timestamp() + make_interval(days => $7))
returning id, owner, name, access, created_by,
  floor(extract(epoch from created_at))::bigint as created_at,
  floor(extract(epoch from expires_at))::bigint as expires_at,
  revoked_at is null and expires_at > clock_timestamp() as live;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.bytea(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.int(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
