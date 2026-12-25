//// This module contains the code to run the sql queries defined in
//// `./src/mcp_hub/reseal_keys/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `reseal_key` query
/// defined in `./src/mcp_hub/reseal_keys/sql/reseal_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ResealKeyRow {
  ResealKeyRow(done: Bool)
}

/// The same key under another secret, if the last one is still there.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn reseal_key(
  db: pog.Connection,
  server: String,
  sealed: BitArray,
  sealed_1: BitArray,
) -> Result(pog.Returned(ResealKeyRow), pog.QueryError) {
  let decoder = {
    use done <- decode.field(0, decode.bool)
    decode.success(ResealKeyRow(done:))
  }

  "-- The same key under another secret, if the last one is still there.
update mcp_hub.server_key
set sealed = $3
where server = $1
  and sealed = $2
returning true as done;
"
  |> pog.query
  |> pog.parameter(pog.text(server))
  |> pog.parameter(pog.bytea(sealed))
  |> pog.parameter(pog.bytea(sealed_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `reseal_person_key` query
/// defined in `./src/mcp_hub/reseal_keys/sql/reseal_person_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ResealPersonKeyRow {
  ResealPersonKeyRow(done: Bool)
}

/// As for a shared key. One that a call is renewing now stays: that call looks for
/// the bytes it has read, and a refresh token works once.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn reseal_person_key(
  db: pog.Connection,
  server: String,
  person: String,
  sealed: BitArray,
  sealed_1: BitArray,
) -> Result(pog.Returned(ResealPersonKeyRow), pog.QueryError) {
  let decoder = {
    use done <- decode.field(0, decode.bool)
    decode.success(ResealPersonKeyRow(done:))
  }

  "-- As for a shared key. One that a call is renewing now stays: that call looks for
-- the bytes it has read, and a refresh token works once.
update mcp_hub.person_key
set sealed = $4
where server = $1
  and person = $2
  and sealed = $3
  and (
    asked_at is null
    or asked_at < clock_timestamp() - interval '30 seconds'
  )
returning true as done;
"
  |> pog.query
  |> pog.parameter(pog.text(server))
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.bytea(sealed))
  |> pog.parameter(pog.bytea(sealed_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sealed_keys` query
/// defined in `./src/mcp_hub/reseal_keys/sql/sealed_keys.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SealedKeysRow {
  SealedKeysRow(
    server: String,
    person: String,
    header: String,
    url: String,
    sealed: BitArray,
    scope: String,
  )
}

/// Every stored key, with the scope of its server. An empty person: the shared key.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sealed_keys(
  db: pog.Connection,
) -> Result(pog.Returned(SealedKeysRow), pog.QueryError) {
  let decoder = {
    use server <- decode.field(0, decode.string)
    use person <- decode.field(1, decode.string)
    use header <- decode.field(2, decode.string)
    use url <- decode.field(3, decode.string)
    use sealed <- decode.field(4, decode.bit_array)
    use scope <- decode.field(5, decode.string)
    decode.success(SealedKeysRow(
      server:,
      person:,
      header:,
      url:,
      sealed:,
      scope:,
    ))
  }

  "-- Every stored key, with the scope of its server. An empty person: the shared key.
select server.name as server,
  '' as person,
  server_key.header,
  server_key.url,
  server_key.sealed,
  server.scope
from mcp_hub.server_key
join mcp_hub.server on server.name = server_key.server
union all
select server.name,
  person_key.person,
  'authorization',
  person_key.url,
  person_key.sealed,
  server.scope
from mcp_hub.person_key
join mcp_hub.server on server.name = person_key.server
order by 1, 2;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
