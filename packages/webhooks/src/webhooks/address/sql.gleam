//// This module contains the code to run the sql queries defined in
//// `./src/webhooks/address/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `read_address` query
/// defined in `./src/webhooks/address/sql/read_address.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadAddressRow {
  ReadAddressRow(url: Option(String), failing_since: String)
}

/// The address of a key. An empty time means that it does not fail.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_address(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadAddressRow), pog.QueryError) {
  let decoder = {
    use url <- decode.field(0, decode.optional(decode.string))
    use failing_since <- decode.field(1, decode.string)
    decode.success(ReadAddressRow(url:, failing_since:))
  }

  "-- The address of a key. An empty time means that it does not fail.
select
  url,
  coalesce(
    to_char(failing_since at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"'),
    ''
  ) as failing_since
from webhooks.address
where key_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The program of this key hears nothing any more. The row is there afterwards in
/// any case, so whoever sets an address at the same moment waits for this change.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn turn_off(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The program of this key hears nothing any more. The row is there afterwards in
-- any case, so whoever sets an address at the same moment waits for this change.
insert into webhooks.address (key_id, url, salt)
values ($1, null, null)
on conflict (key_id) do update
set url = null, salt = null;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// No program hears anything any more. For a restore.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn turn_off_every(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- No program hears anything any more. For a restore.
update webhooks.address
set url = null, salt = null
where url is not null;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Sets where the program of a key hears of its turns, with a new secret.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn turn_on(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Sets where the program of a key hears of its turns, with a new secret.
insert into webhooks.address (key_id, url, salt)
values ($1, $2, $3)
on conflict (key_id) do update
set
  url = excluded.url,
  salt = excluded.salt,
  failing_since = null,
  paused_until = null;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
