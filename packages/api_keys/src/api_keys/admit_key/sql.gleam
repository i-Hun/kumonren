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
    owner: String,
    name: String,
    team: Option(String),
    agent: Option(String),
    revoked: Bool,
    expired: Bool,
    requests: Int,
  )
}

/// The key with this secret. Its request counts among those that its owner sent
/// in the same minute with any key, but only while the key works: whoever found
/// an old one must not use up the minute of the others.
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
    use owner <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use team <- decode.field(3, decode.optional(decode.string))
    use agent <- decode.field(4, decode.optional(decode.string))
    use revoked <- decode.field(5, decode.bool)
    use expired <- decode.field(6, decode.bool)
    use requests <- decode.field(7, decode.int)
    decode.success(UseKeyRow(
      id:,
      owner:,
      name:,
      team:,
      agent:,
      revoked:,
      expired:,
      requests:,
    ))
  }

  "-- The key with this secret. Its request counts among those that its owner sent
-- in the same minute with any key, but only while the key works: whoever found
-- an old one must not use up the minute of the others.
with shown as (
  update api_keys.program_key
  set used_at = case
    when revoked_at is null and expires_at > now() then now()
    else used_at
  end
  where digest = $1
  returning
    id,
    owner,
    name,
    team,
    agent,
    revoked_at is not null as revoked,
    expires_at <= now() as expired
),
counted as (
  insert into api_keys.owner_minute as m (owner, minute, requests)
  select owner, date_trunc('minute', now()), 1
  from shown
  where not revoked and not expired
  on conflict (owner) do update
  set
    minute = greatest(m.minute, excluded.minute),
    requests = case when excluded.minute > m.minute then 1 else m.requests + 1 end
  returning requests
)
select
  shown.id,
  shown.owner,
  shown.name,
  shown.team,
  shown.agent,
  coalesce(shown.revoked, false) as revoked,
  coalesce(shown.expired, false) as expired,
  coalesce((select requests from counted), 0) as requests
from shown;
"
  |> pog.query
  |> pog.parameter(pog.text(digest))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
