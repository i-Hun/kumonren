//// This module contains the code to run the sql queries defined in
//// `./src/api_keys/read_keys/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `hold_payer` query
/// defined in `./src/api_keys/read_keys/sql/hold_payer.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldPayerRow {
  HoldPayerRow(id: String)
}

/// Prevent key revocation or removal of the session's payer through the decision.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_payer(
  db: pog.Connection,
  s_ession_id: String,
) -> Result(pog.Returned(HoldPayerRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(HoldPayerRow(id:))
  }

  "-- Prevent key revocation or removal of the session's payer through the decision.
select k.id
from api_keys.session s
join api_keys.program_key k on k.id = s.key_id
where s.session_id = $1
for share of s, k nowait;
"
  |> pog.query
  |> pog.parameter(pog.text(s_ession_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `ids_of_owner` query
/// defined in `./src/api_keys/read_keys/sql/ids_of_owner.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type IdsOfOwnerRow {
  IdsOfOwnerRow(id: String)
}

/// Also revoked and expired keys: what was done to them stays in the log.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn ids_of_owner(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(IdsOfOwnerRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(IdsOfOwnerRow(id:))
  }

  "-- Also revoked and expired keys: what was done to them stays in the log.
select id
from api_keys.program_key
where owner = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `key_of_session` query
/// defined in `./src/api_keys/read_keys/sql/key_of_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type KeyOfSessionRow {
  KeyOfSessionRow(id: String, owner: String, revoked: Bool, expired: Bool)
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
    use owner <- decode.field(1, decode.string)
    use revoked <- decode.field(2, decode.bool)
    use expired <- decode.field(3, decode.bool)
    decode.success(KeyOfSessionRow(id:, owner:, revoked:, expired:))
  }

  "-- The key of a conversation, and whether it still works.
select
  k.id,
  k.owner,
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
    owner: String,
    name: String,
    team: Option(String),
    agent: Option(String),
    created_at: Int,
    expires_at: Int,
    used_at: Int,
    expired: Bool,
  )
}

/// The keys that nobody revoked, the newest first: of these owners, or of all.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_keys(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: Bool,
) -> Result(pog.Returned(ListKeysRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use owner <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use team <- decode.field(3, decode.optional(decode.string))
    use agent <- decode.field(4, decode.optional(decode.string))
    use created_at <- decode.field(5, decode.int)
    use expires_at <- decode.field(6, decode.int)
    use used_at <- decode.field(7, decode.int)
    use expired <- decode.field(8, decode.bool)
    decode.success(ListKeysRow(
      id:,
      owner:,
      name:,
      team:,
      agent:,
      created_at:,
      expires_at:,
      used_at:,
      expired:,
    ))
  }

  "-- The keys that nobody revoked, the newest first: of these owners, or of all.
select
  id,
  owner,
  name,
  team,
  agent,
  extract(epoch from created_at)::bigint as created_at,
  extract(epoch from expires_at)::bigint as expires_at,
  coalesce(extract(epoch from used_at), 0)::bigint as used_at,
  expires_at <= now() as expired
from api_keys.program_key
where (owner = any($1::text[]) or $2) and revoked_at is null
order by created_at desc, id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.bool(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `paid_sessions` query
/// defined in `./src/api_keys/read_keys/sql/paid_sessions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PaidSessionsRow {
  PaidSessionsRow(session_id: String)
}

/// Membership does not depend on whether the key still works.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn paid_sessions(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(PaidSessionsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(PaidSessionsRow(session_id:))
  }

  "-- Membership does not depend on whether the key still works.
select session_id from api_keys.session where session_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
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
  ReadKeyRow(
    id: String,
    owner: String,
    name: String,
    team: Option(String),
    agent: Option(String),
    revoked: Bool,
    expired: Bool,
  )
}

/// A key and whether it still works.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_key(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadKeyRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use owner <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use team <- decode.field(3, decode.optional(decode.string))
    use agent <- decode.field(4, decode.optional(decode.string))
    use revoked <- decode.field(5, decode.bool)
    use expired <- decode.field(6, decode.bool)
    decode.success(ReadKeyRow(
      id:,
      owner:,
      name:,
      team:,
      agent:,
      revoked:,
      expired:,
    ))
  }

  "-- A key and whether it still works.
select
  id,
  owner,
  name,
  team,
  agent,
  revoked_at is not null as revoked,
  expires_at <= now() as expired
from api_keys.program_key
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
