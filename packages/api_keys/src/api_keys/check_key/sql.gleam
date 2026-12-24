//// This module contains the code to run the sql queries defined in
//// `./src/api_keys/check_key/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_by_digest` query
/// defined in `./src/api_keys/check_key/sql/find_by_digest.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindByDigestRow {
  FindByDigestRow(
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

/// Runs the `find_by_digest` query
/// defined in `./src/api_keys/check_key/sql/find_by_digest.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_by_digest(
  db: pog.Connection,
  arg_1: BitArray,
) -> Result(pog.Returned(FindByDigestRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use owner <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use access <- decode.field(3, decode.string)
    use created_by <- decode.field(4, decode.string)
    use created_at <- decode.field(5, decode.int)
    use expires_at <- decode.field(6, decode.int)
    use live <- decode.field(7, decode.bool)
    decode.success(FindByDigestRow(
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

  "select id, owner, name, access, created_by,
  floor(extract(epoch from created_at))::bigint as created_at,
  floor(extract(epoch from expires_at))::bigint as expires_at,
  revoked_at is null and expires_at > clock_timestamp() as live
from api_keys.key
where digest = $1;
"
  |> pog.query
  |> pog.parameter(pog.bytea(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_by_id` query
/// defined in `./src/api_keys/check_key/sql/find_by_id.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindByIdRow {
  FindByIdRow(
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

/// Runs the `find_by_id` query
/// defined in `./src/api_keys/check_key/sql/find_by_id.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_by_id(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindByIdRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use owner <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use access <- decode.field(3, decode.string)
    use created_by <- decode.field(4, decode.string)
    use created_at <- decode.field(5, decode.int)
    use expires_at <- decode.field(6, decode.int)
    use live <- decode.field(7, decode.bool)
    decode.success(FindByIdRow(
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

  "select id, owner, name, access, created_by,
  floor(extract(epoch from created_at))::bigint as created_at,
  floor(extract(epoch from expires_at))::bigint as expires_at,
  revoked_at is null and expires_at > clock_timestamp() as live
from api_keys.key
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
