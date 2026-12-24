//// This module contains the code to run the sql queries defined in
//// `./src/api_keys/read_keys/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `key_of_session` query
/// defined in `./src/api_keys/read_keys/sql/key_of_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type KeyOfSessionRow {
  KeyOfSessionRow(id: String, revoked: Bool, expired: Bool)
}

/// The key of a conversation, and whether it still works.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn key_of_session(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(KeyOfSessionRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use revoked <- decode.field(1, decode.bool)
    use expired <- decode.field(2, decode.bool)
    decode.success(KeyOfSessionRow(id:, revoked:, expired:))
  }

  "-- The key of a conversation, and whether it still works.
select
  k.id,
  k.revoked_at is not null as revoked,
  k.expires_at <= now() as expired
from api_keys.session s
join api_keys.program_key k on k.id = s.key_id
where s.session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_keys` query
/// defined in `./src/api_keys/read_keys/sql/list_keys.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListKeysRow {
  ListKeysRow(
    id: String,
    name: String,
    team: Option(String),
    agent: Option(String),
    created_at: Int,
    expires_at: Int,
    used_at: Int,
    expired: Bool,
  )
}

/// The keys of a person that nobody revoked, the newest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_keys(
  db: pog.Connection,
  person_id: String,
) -> Result(pog.Returned(ListKeysRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use team <- decode.field(2, decode.optional(decode.string))
    use agent <- decode.field(3, decode.optional(decode.string))
    use created_at <- decode.field(4, decode.int)
    use expires_at <- decode.field(5, decode.int)
    use used_at <- decode.field(6, decode.int)
    use expired <- decode.field(7, decode.bool)
    decode.success(ListKeysRow(
      id:,
      name:,
      team:,
      agent:,
      created_at:,
      expires_at:,
      used_at:,
      expired:,
    ))
  }

  "-- The keys of a person that nobody revoked, the newest first.
select
  id,
  name,
  team,
  agent,
  extract(epoch from created_at)::bigint as created_at,
  extract(epoch from expires_at)::bigint as expires_at,
  coalesce(extract(epoch from used_at), 0)::bigint as used_at,
  expires_at <= now() as expired
from api_keys.program_key
where person_id = $1 and revoked_at is null
order by created_at desc, id;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_key` query
/// defined in `./src/api_keys/read_keys/sql/read_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadKeyRow {
  ReadKeyRow(revoked: Bool, expired: Bool)
}

/// Whether a key still works.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_key(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadKeyRow), pog.QueryError) {
  let decoder = {
    use revoked <- decode.field(0, decode.bool)
    use expired <- decode.field(1, decode.bool)
    decode.success(ReadKeyRow(revoked:, expired:))
  }

  "-- Whether a key still works.
select revoked_at is not null as revoked, expires_at <= now() as expired
from api_keys.program_key
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
