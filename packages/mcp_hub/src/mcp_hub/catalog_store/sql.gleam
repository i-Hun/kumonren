//// This module contains the code to run the sql queries defined in
//// `./src/mcp_hub/catalog_store/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A name that is taken stays with its scope.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_server(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A name that is taken stays with its scope.
insert into mcp_hub.server (name, scope)
values ($1, $2)
on conflict (name) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Include servers that may become visible by publication, switch or admission.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_servers(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Include servers that may become visible by publication, switch or admission.
lock table mcp_hub.server in share mode;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_scope_servers` query
/// defined in `./src/mcp_hub/catalog_store/sql/list_scope_servers.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListScopeServersRow {
  ListScopeServersRow(
    name: String,
    scope: String,
    teams: List(String),
    enabled: Bool,
  )
}

/// Every server of a scope, also those that are switched off.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_scope_servers(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(ListScopeServersRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use teams <- decode.field(2, decode.list(decode.string))
    use enabled <- decode.field(3, decode.bool)
    decode.success(ListScopeServersRow(name:, scope:, teams:, enabled:))
  }

  "-- Every server of a scope, also those that are switched off.
select name, scope, coalesce(teams, '{}') as teams, enabled
from mcp_hub.server
where scope = $1
order by name;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_servers` query
/// defined in `./src/mcp_hub/catalog_store/sql/list_servers.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListServersRow {
  ListServersRow(name: String, scope: String, teams: List(String))
}

/// Every server that is switched on.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_servers(
  db: pog.Connection,
) -> Result(pog.Returned(ListServersRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use teams <- decode.field(2, decode.list(decode.string))
    decode.success(ListServersRow(name:, scope:, teams:))
  }

  "-- Every server that is switched on.
select name, scope, coalesce(teams, '{}') as teams
from mcp_hub.server
where enabled
order by name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_server` query
/// defined in `./src/mcp_hub/catalog_store/sql/lock_server.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockServerRow {
  LockServerRow(scope: String)
}

/// Two versions of one server are published one after the other.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_server(
  db: pog.Connection,
  name: String,
) -> Result(pog.Returned(LockServerRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(LockServerRow(scope:))
  }

  "-- Two versions of one server are published one after the other.
select scope
from mcp_hub.server
where name = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `set_teams` query
/// defined in `./src/mcp_hub/catalog_store/sql/set_teams.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SetTeamsRow {
  SetTeamsRow(changed: Bool)
}

/// Who may use a server: no team means everybody in its scope. One row, with
/// whether that is new.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_teams(
  db: pog.Connection,
  name: String,
  arg_2: List(String),
) -> Result(pog.Returned(SetTeamsRow), pog.QueryError) {
  let decoder = {
    use changed <- decode.field(0, decode.bool)
    decode.success(SetTeamsRow(changed:))
  }

  "-- Who may use a server: no team means everybody in its scope. One row, with
-- whether that is new.
with server_before as (
  select name, teams
  from mcp_hub.server
  where name = $1
  for update
)
update mcp_hub.server
set teams = nullif($2::text[], '{}')
from server_before
where server.name = server_before.name
returning server.teams is distinct from server_before.teams as changed;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `switch_all_off` query
/// defined in `./src/mcp_hub/catalog_store/sql/switch_all_off.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SwitchAllOffRow {
  SwitchAllOffRow(name: String, scope: String)
}

/// Every server that was on, for a restored database.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn switch_all_off(
  db: pog.Connection,
) -> Result(pog.Returned(SwitchAllOffRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    decode.success(SwitchAllOffRow(name:, scope:))
  }

  "-- Every server that was on, for a restored database.
update mcp_hub.server
set enabled = false
where enabled
returning name, scope;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `switch_server` query
/// defined in `./src/mcp_hub/catalog_store/sql/switch_server.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SwitchServerRow {
  SwitchServerRow(was_enabled: Bool)
}

/// One row when this scope has such a server: whether it was on before.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn switch_server(
  db: pog.Connection,
  name: String,
  scope: String,
  enabled: Bool,
) -> Result(pog.Returned(SwitchServerRow), pog.QueryError) {
  let decoder = {
    use was_enabled <- decode.field(0, decode.bool)
    decode.success(SwitchServerRow(was_enabled:))
  }

  "-- One row when this scope has such a server: whether it was on before.
with server_before as (
  select name, enabled
  from mcp_hub.server
  where name = $1 and scope = $2
  for update
)
update mcp_hub.server
set enabled = $3
from server_before
where server.name = server_before.name
returning server_before.enabled as was_enabled;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.bool(enabled))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
