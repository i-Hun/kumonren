//// This module contains the code to run the sql queries defined in
//// `./src/api_keys/create_key/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `add_key` query
/// defined in `./src/api_keys/create_key/sql/add_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AddKeyRow {
  AddKeyRow(id: String, expires_at: Int)
}

/// Whoever repeats the request never saw the secret, so the key gets the new one.
/// No row: a program has used the key, or the repeat asks for another key.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_key(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
  arg_8: Float,
) -> Result(pog.Returned(AddKeyRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use expires_at <- decode.field(1, decode.int)
    decode.success(AddKeyRow(id:, expires_at:))
  }

  "-- Whoever repeats the request never saw the secret, so the key gets the new one.
-- No row: a program has used the key, or the repeat asks for another key.
insert into api_keys.program_key as k (
  id,
  digest,
  person_id,
  request_key,
  name,
  team,
  agent,
  expires_at
)
values (
  $1,
  $2,
  $3,
  $4,
  $5,
  nullif($6::text, ''),
  nullif($7::text, ''),
  now() + make_interval(secs => $8)
)
on conflict (person_id, request_key) do update
set
  digest = excluded.digest,
  expires_at = excluded.expires_at
where k.used_at is null
  and k.revoked_at is null
  and k.name = excluded.name
  and k.team is not distinct from excluded.team
  and k.agent is not distinct from excluded.agent
returning k.id, extract(epoch from k.expires_at)::bigint as expires_at;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.float(arg_8))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `count_others` query
/// defined in `./src/api_keys/create_key/sql/count_others.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountOthersRow {
  CountOthersRow(found: Int)
}

/// The keys of a person that work now, without the one of this request.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_others(
  db: pog.Connection,
  person_id: String,
  arg_2: String,
) -> Result(pog.Returned(CountOthersRow), pog.QueryError) {
  let decoder = {
    use found <- decode.field(0, decode.int)
    decode.success(CountOthersRow(found:))
  }

  "-- The keys of a person that work now, without the one of this request.
select count(*) as found
from api_keys.program_key
where person_id = $1
  and request_key <> $2
  and revoked_at is null
  and expires_at > now();
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_person` query
/// defined in `./src/api_keys/create_key/sql/lock_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockPersonRow {
  LockPersonRow(locked: Int)
}

/// One new key of a person at a time, or two could pass the limit together.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_person(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockPersonRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.int)
    decode.success(LockPersonRow(locked:))
  }

  "-- One new key of a person at a time, or two could pass the limit together.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('api_keys.person:' || $1::text, 0));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
