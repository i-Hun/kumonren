//// This module contains the code to run the sql queries defined in
//// `./src/mcp_hub/key_store/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `claim_renewal` query
/// defined in `./src/mcp_hub/key_store/sql/claim_renewal.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ClaimRenewalRow {
  ClaimRenewalRow(mine: Bool)
}

/// One call at a time asks the provider. One that died leaves the turn to the next
/// after half a minute, longer than any question to a provider lasts.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn claim_renewal(
  db: pog.Connection,
  server: String,
  person: String,
  sealed: BitArray,
) -> Result(pog.Returned(ClaimRenewalRow), pog.QueryError) {
  let decoder = {
    use mine <- decode.field(0, decode.bool)
    decode.success(ClaimRenewalRow(mine:))
  }

  "-- One call at a time asks the provider. One that died leaves the turn to the next
-- after half a minute, longer than any question to a provider lasts.
update mcp_hub.person_key
set asked_at = clock_timestamp()
where server = $1
  and person = $2
  and sealed = $3
  and (
    asked_at is null
    or asked_at < clock_timestamp() - interval '30 seconds'
  )
returning true as mine;
"
  |> pog.query
  |> pog.parameter(pog.text(server))
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.bytea(sealed))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A person connects a server that they may have disconnected.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn come_back(
  db: pog.Connection,
  server: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A person connects a server that they may have disconnected.
delete from mcp_hub.person_left
where server = $1
  and person = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(server))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `connected_people` query
/// defined in `./src/mcp_hub/key_store/sql/connected_people.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ConnectedPeopleRow {
  ConnectedPeopleRow(person: String, server: String, url: String)
}

/// As `connected_servers.sql`, for each of these people.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn connected_people(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ConnectedPeopleRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    use server <- decode.field(1, decode.string)
    use url <- decode.field(2, decode.string)
    decode.success(ConnectedPeopleRow(person:, server:, url:))
  }

  "-- As `connected_servers.sql`, for each of these people.
select person, server, url
from mcp_hub.person_key
where person = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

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

/// A row you get from running the `drop_person_key` query
/// defined in `./src/mcp_hub/key_store/sql/drop_person_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DropPersonKeyRow {
  DropPersonKeyRow(scope: String)
}

/// The provider takes this key no more. Another one stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_person_key(
  db: pog.Connection,
  person_key_server: String,
  person_key_person: String,
  person_key_sealed: BitArray,
) -> Result(pog.Returned(DropPersonKeyRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(DropPersonKeyRow(scope:))
  }

  "-- The provider takes this key no more. Another one stays.
delete from mcp_hub.person_key
using mcp_hub.server
where person_key.server = $1
  and person_key.person = $2
  and person_key.sealed = $3
  and server.name = person_key.server
returning server.scope;
"
  |> pog.query
  |> pog.parameter(pog.text(person_key_server))
  |> pog.parameter(pog.text(person_key_person))
  |> pog.parameter(pog.bytea(person_key_sealed))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `expire_person_key` query
/// defined in `./src/mcp_hub/key_store/sql/expire_person_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ExpirePersonKeyRow {
  ExpirePersonKeyRow(expired: Bool)
}

/// The server refused this key: the next call gets a new one first. A key that is
/// being renewed stays as it is, so that its refresh token is used once.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn expire_person_key(
  db: pog.Connection,
  server: String,
  person: String,
  arg_3: BitArray,
) -> Result(pog.Returned(ExpirePersonKeyRow), pog.QueryError) {
  let decoder = {
    use expired <- decode.field(0, decode.bool)
    decode.success(ExpirePersonKeyRow(expired:))
  }

  "-- The server refused this key: the next call gets a new one first. A key that is
-- being renewed stays as it is, so that its refresh token is used once.
update mcp_hub.person_key
set expires_at = clock_timestamp()
where server = $1
  and person = $2
  and uuid_send(grant_version) = $3
  and asked_at is null
returning true as expired;
"
  |> pog.query
  |> pog.parameter(pog.text(server))
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.bytea(arg_3))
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
  FindPersonKeyRow(url: String, sealed: BitArray, grant_version: BitArray)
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
    use grant_version <- decode.field(2, decode.bit_array)
    decode.success(FindPersonKeyRow(url:, sealed:, grant_version:))
  }

  "-- The key of one person for one server, encrypted.
select url, sealed, uuid_send(grant_version) as grant_version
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

/// A row you get from running the `is_person_key_old` query
/// defined in `./src/mcp_hub/key_store/sql/is_person_key_old.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type IsPersonKeyOldRow {
  IsPersonKeyOldRow(old: Bool)
}

/// No row when this key is not kept any more. Two minutes are longer than a call
/// takes from here to its server.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn is_person_key_old(
  db: pog.Connection,
  server: String,
  person: String,
  arg_3: BitArray,
) -> Result(pog.Returned(IsPersonKeyOldRow), pog.QueryError) {
  let decoder = {
    use old <- decode.field(0, decode.bool)
    decode.success(IsPersonKeyOldRow(old:))
  }

  "-- No row when this key is not kept any more. Two minutes are longer than a call
-- takes from here to its server.
select
  coalesce(expires_at < clock_timestamp() + interval '2 minutes', false) as old
from mcp_hub.person_key
where server = $1
  and person = $2
  and sealed = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(server))
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.bytea(arg_3))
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

/// One key for a server and a person: a new one takes the place of the last. Zero
/// seconds: nobody knows how long it holds.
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
  arg_5: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- One key for a server and a person: a new one takes the place of the last. Zero
-- seconds: nobody knows how long it holds.
insert into mcp_hub.person_key (server, person, url, sealed, expires_at)
values (
  $1,
  $2,
  $3,
  $4,
  clock_timestamp() + nullif($5::int, 0) * interval '1 second'
)
on conflict (server, person) do update
set url = excluded.url,
  sealed = excluded.sealed,
  grant_version = gen_random_uuid(),
  expires_at = excluded.expires_at,
  asked_at = null,
  changed_at = clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.bytea(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A person disconnects a server, if there is one of this name. The row is locked
/// also when it was there.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn leave(
  db: pog.Connection,
  name: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A person disconnects a server, if there is one of this name. The row is locked
-- also when it was there.
insert into mcp_hub.person_left (server, person)
select name, $2::text
from mcp_hub.server
where name = $1
on conflict (server, person) do update
set left_at = person_left.left_at;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `left_servers` query
/// defined in `./src/mcp_hub/key_store/sql/left_servers.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LeftServersRow {
  LeftServersRow(server: String)
}

/// The servers that a person disconnected.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn left_servers(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LeftServersRow), pog.QueryError) {
  let decoder = {
    use server <- decode.field(0, decode.string)
    decode.success(LeftServersRow(server:))
  }

  "-- The servers that a person disconnected.
select server
from mcp_hub.person_left
where person = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_key_target` query
/// defined in `./src/mcp_hub/key_store/sql/lock_key_target.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockKeyTargetRow {
  LockKeyTargetRow(name: String)
}

/// Share the server row with other key saves, but not with catalog changes.
/// The scope and active state are checked again if a catalog writer was ahead.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_key_target(
  db: pog.Connection,
  name: String,
  scope: String,
) -> Result(pog.Returned(LockKeyTargetRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(LockKeyTargetRow(name:))
  }

  "-- Share the server row with other key saves, but not with catalog changes.
-- The scope and active state are checked again if a catalog writer was ahead.
select name
from mcp_hub.server
where name = $1 and scope = $2 and enabled
for share;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `renew_person_key` query
/// defined in `./src/mcp_hub/key_store/sql/renew_person_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RenewPersonKeyRow {
  RenewPersonKeyRow(kept: Bool)
}

/// The next key takes the place of the last one, if that is still there.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn renew_person_key(
  db: pog.Connection,
  server: String,
  person: String,
  sealed: BitArray,
  arg_4: BitArray,
  arg_5: Int,
) -> Result(pog.Returned(RenewPersonKeyRow), pog.QueryError) {
  let decoder = {
    use kept <- decode.field(0, decode.bool)
    decode.success(RenewPersonKeyRow(kept:))
  }

  "-- The next key takes the place of the last one, if that is still there.
update mcp_hub.person_key
set sealed = $4,
  grant_version = gen_random_uuid(),
  expires_at = clock_timestamp() + nullif($5::int, 0) * interval '1 second',
  asked_at = null
where server = $1
  and person = $2
  and sealed = $3
returning true as kept;
"
  |> pog.query
  |> pog.parameter(pog.text(server))
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.bytea(sealed))
  |> pog.parameter(pog.bytea(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `shared_headers` query
/// defined in `./src/mcp_hub/key_store/sql/shared_headers.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SharedHeadersRow {
  SharedHeadersRow(server: String, header: String)
}

/// The header of the shared key of each of these servers that has one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn shared_headers(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(SharedHeadersRow), pog.QueryError) {
  let decoder = {
    use server <- decode.field(0, decode.string)
    use header <- decode.field(1, decode.string)
    decode.success(SharedHeadersRow(server:, header:))
  }

  "-- The header of the shared key of each of these servers that has one.
select server, header
from mcp_hub.server_key
where server = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
