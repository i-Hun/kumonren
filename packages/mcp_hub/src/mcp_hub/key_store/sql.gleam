//// This module contains the code to run the sql queries defined in
//// `./src/mcp_hub/key_store/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_key` query
/// defined in `./src/mcp_hub/key_store/sql/find_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindKeyRow {
  FindKeyRow(server: String, header: String, url: String, sealed: BitArray)
}

/// The key of one server, encrypted.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_key(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindKeyRow), pog.QueryError) {
  let decoder = {
    use server <- decode.field(0, decode.string)
    use header <- decode.field(1, decode.string)
    use url <- decode.field(2, decode.string)
    use sealed <- decode.field(3, decode.bit_array)
    decode.success(FindKeyRow(server:, header:, url:, sealed:))
  }

  "-- The key of one server, encrypted.
select server, header, url, sealed
from mcp_hub.server_key
where server = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `forget_key` query
/// defined in `./src/mcp_hub/key_store/sql/forget_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ForgetKeyRow {
  ForgetKeyRow(server: String)
}

/// One row when this scope has such a server and there was a key.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_key(
  db: pog.Connection,
  server_key_server: String,
  server_scope: String,
) -> Result(pog.Returned(ForgetKeyRow), pog.QueryError) {
  let decoder = {
    use server <- decode.field(0, decode.string)
    decode.success(ForgetKeyRow(server:))
  }

  "-- One row when this scope has such a server and there was a key.
delete from mcp_hub.server_key
using mcp_hub.server
where server_key.server = $1
  and server.name = server_key.server
  and server.scope = $2
returning server_key.server;
"
  |> pog.query
  |> pog.parameter(pog.text(server_key_server))
  |> pog.parameter(pog.text(server_scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// One key for a server: a new one takes the place of the last.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_key(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: BitArray,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- One key for a server: a new one takes the place of the last.
insert into mcp_hub.server_key (server, header, url, sealed, changed_by)
values ($1, $2, $3, $4, $5)
on conflict (server) do update
set header = excluded.header,
  url = excluded.url,
  sealed = excluded.sealed,
  changed_by = excluded.changed_by,
  changed_at = clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.bytea(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
