//// This module contains the code to run the sql queries defined in
//// `./src/rights/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `administrators` query
/// defined in `./src/rights/sql/administrators.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AdministratorsRow {
  AdministratorsRow(person: String)
}

/// Who is an administrator now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn administrators(
  db: pog.Connection,
) -> Result(pog.Returned(AdministratorsRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    decode.success(AdministratorsRow(person:))
  }

  "-- Who is an administrator now.
select a.person
from rights.role_change a
where a.scope = 'company'
  and a.role = 'lead'
  and not exists (
    select 1
    from rights.role_change later
    where later.scope = a.scope and later.person = a.person
      and later.change > a.change
  )
order by a.person;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_scope` query
/// defined in `./src/rights/sql/find_scope.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindScopeRow {
  FindScopeRow(scope: String)
}

/// Whether this scope exists.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_scope(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindScopeRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(FindScopeRow(scope:))
  }

  "-- Whether this scope exists.
select scope from rights.scope where scope = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_session` query
/// defined in `./src/rights/sql/find_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindSessionRow {
  FindSessionRow(session_id: String)
}

/// The personal conversation that this person calls so.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_session(
  db: pog.Connection,
  person: String,
  name: String,
) -> Result(pog.Returned(FindSessionRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(FindSessionRow(session_id:))
  }

  "-- The personal conversation that this person calls so.
select session_id
from rights.session
where person = $1 and name = $2 and team is null
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_team_session` query
/// defined in `./src/rights/sql/find_team_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindTeamSessionRow {
  FindTeamSessionRow(session_id: String)
}

/// The conversation with the agent of this team that this person calls so.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_team_session(
  db: pog.Connection,
  person: String,
  name: String,
  team: String,
) -> Result(pog.Returned(FindTeamSessionRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(FindTeamSessionRow(session_id:))
  }

  "-- The conversation with the agent of this team that this person calls so.
select session_id
from rights.session
where person = $1 and name = $2 and team = $3
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.text(team))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `held_by` query
/// defined in `./src/rights/sql/held_by.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HeldByRow {
  HeldByRow(scopes: List(String), roles: List(String))
}

/// The active roles of one person in one row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn held_by(
  db: pog.Connection,
  person: String,
) -> Result(pog.Returned(HeldByRow), pog.QueryError) {
  let decoder = {
    use scopes <- decode.field(0, decode.list(decode.string))
    use roles <- decode.field(1, decode.list(decode.string))
    decode.success(HeldByRow(scopes:, roles:))
  }

  "-- The active roles of one person in one row.
select
  coalesce(array_agg(latest.scope order by latest.scope), '{}') as scopes,
  coalesce(array_agg(latest.role order by latest.scope), '{}') as roles
from (
  select distinct on (scope) scope, role
  from rights.role_change
  where person = $1
  order by scope, change desc
) latest
where latest.role is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// An empty text means no role: the person is out.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_change(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- An empty text means no role: the person is out.
insert into rights.role_change (scope, person, change, role, changed_by)
values ($1, $2, $3, nullif($4, ''), $5);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `last_change` query
/// defined in `./src/rights/sql/last_change.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LastChangeRow {
  LastChangeRow(change: Int, role: Option(String), changed_by: String)
}

/// The last change of the role of one person in one scope.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn last_change(
  db: pog.Connection,
  scope: String,
  person: String,
) -> Result(pog.Returned(LastChangeRow), pog.QueryError) {
  let decoder = {
    use change <- decode.field(0, decode.int)
    use role <- decode.field(1, decode.optional(decode.string))
    use changed_by <- decode.field(2, decode.string)
    decode.success(LastChangeRow(change:, role:, changed_by:))
  }

  "-- The last change of the role of one person in one scope.
select change, role, changed_by
from rights.role_change
where scope = $1 and person = $2
order by change desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_scopes` query
/// defined in `./src/rights/sql/lock_scopes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockScopesRow {
  LockScopesRow(scope: String)
}

/// Every change of a role holds the company, so changes come one after another
/// and nobody uses a right that is being taken away.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_scopes(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(LockScopesRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(LockScopesRow(scope:))
  }

  "-- Every change of a role holds the company, so changes come one after another
-- and nobody uses a right that is being taken away.
select scope
from rights.scope
where scope = 'company' or scope = $1
order by scope
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `try_hold_roles` query
/// defined in `./src/rights/sql/try_hold_roles.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TryHoldRolesRow {
  TryHoldRolesRow(scope: String)
}

/// Role writers all lock this row; never wait behind restore or disable.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn try_hold_roles(
  db: pog.Connection,
) -> Result(pog.Returned(TryHoldRolesRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(TryHoldRolesRow(scope:))
  }

  "-- Role writers all lock this row; never wait behind restore or disable.
select scope from rights.scope where scope = 'company' for share nowait;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
