//// This module contains the code to run the sql queries defined in
//// `./src/api_keys/list_keys/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_keys` query
/// defined in `./src/api_keys/list_keys/sql/list_keys.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListKeysRow {
  ListKeysRow(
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

/// An empty owner means everybody.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_keys(
  db: pog.Connection,
  owner: String,
) -> Result(pog.Returned(ListKeysRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use owner <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use access <- decode.field(3, decode.string)
    use created_by <- decode.field(4, decode.string)
    use created_at <- decode.field(5, decode.int)
    use expires_at <- decode.field(6, decode.int)
    use live <- decode.field(7, decode.bool)
    decode.success(ListKeysRow(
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

  "-- An empty owner means everybody.
select id, owner, name, access, created_by,
  floor(extract(epoch from created_at))::bigint as created_at,
  floor(extract(epoch from expires_at))::bigint as expires_at,
  revoked_at is null and expires_at > clock_timestamp() as live
from api_keys.key
where $1 = '' or owner = $1
order by key.created_at desc, id;
"
  |> pog.query
  |> pog.parameter(pog.text(owner))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
