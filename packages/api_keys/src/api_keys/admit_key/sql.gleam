//// This module contains the code to run the sql queries defined in
//// `./src/api_keys/admit_key/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `use_key` query
/// defined in `./src/api_keys/admit_key/sql/use_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UseKeyRow {
  UseKeyRow(
    id: String,
    person_id: String,
    name: String,
    team: Option(String),
    agent: Option(String),
    requests: Int,
    revoked: Bool,
    expired: Bool,
  )
}

/// The key with this secret. The request counts among those of the same minute.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn use_key(
  db: pog.Connection,
  digest: String,
) -> Result(pog.Returned(UseKeyRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use person_id <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use team <- decode.field(3, decode.optional(decode.string))
    use agent <- decode.field(4, decode.optional(decode.string))
    use requests <- decode.field(5, decode.int)
    use revoked <- decode.field(6, decode.bool)
    use expired <- decode.field(7, decode.bool)
    decode.success(UseKeyRow(
      id:,
      person_id:,
      name:,
      team:,
      agent:,
      requests:,
      revoked:,
      expired:,
    ))
  }

  "-- The key with this secret. The request counts among those of the same minute.
update api_keys.program_key
set
  requests = case
    when date_trunc('minute', used_at) = date_trunc('minute', now())
      then requests + 1
    else 1
  end,
  used_at = now()
where digest = $1
returning
  id,
  person_id,
  name,
  team,
  agent,
  requests,
  revoked_at is not null as revoked,
  expires_at <= now() as expired;
"
  |> pog.query
  |> pog.parameter(pog.text(digest))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
