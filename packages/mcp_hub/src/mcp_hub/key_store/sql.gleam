//// This module contains the code to run the sql queries defined in
//// `./src/mcp_hub/key_store/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `connected_servers` query
/// defined in `./src/mcp_hub/key_store/sql/connected_servers.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ConnectedServersRow {
  ConnectedServersRow(server: String, url: String)
}

/// The servers for which a person has a key, with the address that it is for.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn connected_servers(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ConnectedServersRow), pog.QueryError) {
  let decoder = {
    use server <- decode.field(0, decode.string)
    use url <- decode.field(1, decode.string)
    decode.success(ConnectedServersRow(server:, url:))
  }

  "-- The servers for which a person has a key, with the address that it is for.
select server, url
from mcp_hub.person_key
where person = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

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

/// A row you get from running the `find_person_key` query
/// defined in `./src/mcp_hub/key_store/sql/find_person_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindPersonKeyRow {
  FindPersonKeyRow(url: String, sealed: BitArray)
}

/// The key of one person for one server, encrypted.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_person_key(
  db: pog.Connection,
  server: String,
  arg_2: String,
) -> Result(pog.Returned(FindPersonKeyRow), pog.QueryError) {
  let decoder = {
    use url <- decode.field(0, decode.string)
    use sealed <- decode.field(1, decode.bit_array)
    decode.success(FindPersonKeyRow(url:, sealed:))
  }

  "-- The key of one person for one server, encrypted.
select url, sealed
from mcp_hub.person_key
where server = $1
  and person = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(server))
  |> pog.parameter(pog.text(arg_2))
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

/// All keys of a person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_person(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- All keys of a person.
delete from mcp_hub.person_key
where person = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `forget_person_key` query
/// defined in `./src/mcp_hub/key_store/sql/forget_person_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ForgetPersonKeyRow {
  ForgetPersonKeyRow(scope: String)
}

/// One row, with the scope of the server, when this person had a key for it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_person_key(
  db: pog.Connection,
  person_key_server: String,
  person_key_person: String,
) -> Result(pog.Returned(ForgetPersonKeyRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(ForgetPersonKeyRow(scope:))
  }

  "-- One row, with the scope of the server, when this person had a key for it.
delete from mcp_hub.person_key
using mcp_hub.server
where person_key.server = $1
  and person_key.person = $2
  and server.name = person_key.server
returning server.scope;
"
  |> pog.query
  |> pog.parameter(pog.text(person_key_server))
  |> pog.parameter(pog.text(person_key_person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The keys of all persons.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_persons(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The keys of all persons.
delete from mcp_hub.person_key;
"
  |> pog.query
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

/// One key for a server and a person: a new one takes the place of the last.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_person_key(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: BitArray,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- One key for a server and a person: a new one takes the place of the last.
insert into mcp_hub.person_key (server, person, url, sealed)
values ($1, $2, $3, $4)
on conflict (server, person) do update
set url = excluded.url,
  sealed = excluded.sealed,
  changed_at = clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.bytea(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
