//// This module contains the code to run the sql queries defined in
//// `./test/rights/database/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A test gives a conversation to somebody else.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn change_owner(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A test gives a conversation to somebody else.
update rights.session
set person = 'eve'
where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `change_role` query
/// defined in `./test/rights/database/sql/change_role.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn change_role(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update rights.role_change set role = 'lead' where scope = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `delete_roles` query
/// defined in `./test/rights/database/sql/delete_roles.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_roles(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from rights.role_change where scope = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `delete_scope` query
/// defined in `./test/rights/database/sql/delete_scope.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_scope(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from rights.scope where scope = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `delete_session` query
/// defined in `./test/rights/database/sql/delete_session.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_session(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from rights.session where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The tests share one company: each starts without an administrator.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn dismiss_administrators(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The tests share one company: each starts without an administrator.
insert into rights.role_change (scope, person, change, role, changed_by)
select r.scope, r.person, max(r.change) + 1, null, 'test'
from rights.role_change r
where r.scope = 'company'
group by r.scope, r.person;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `fresh_uuid` query
/// defined in `./test/rights/database/sql/fresh_uuid.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FreshUuidRow {
  FreshUuidRow(id: String)
}

/// An identity that cannot pick up any role saved by another test run.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn fresh_uuid(
  db: pog.Connection,
) -> Result(pog.Returned(FreshUuidRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(FreshUuidRow(id:))
  }

  "-- An identity that cannot pick up any role saved by another test run.
select gen_random_uuid()::text as id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_company` query
/// defined in `./test/rights/database/sql/hold_company.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldCompanyRow {
  HoldCompanyRow(scope: String)
}

/// Holds the lock that every change of a role takes, so that others wait.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_company(
  db: pog.Connection,
) -> Result(pog.Returned(HoldCompanyRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(HoldCompanyRow(scope:))
  }

  "-- Holds the lock that every change of a role takes, so that others wait.
select scope
from rights.scope
where scope = 'company'
for update;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A test writes a role without the rules of the module.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_role(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A test writes a role without the rules of the module.
insert into rights.role_change (scope, person, change, role, changed_by)
values ($1, 'ann', 1, $2, 'test');
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `truncate_roles` query
/// defined in `./test/rights/database/sql/truncate_roles.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn truncate_roles(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "truncate rights.role_change;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting` query
/// defined in `./test/rights/database/sql/waiting.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingRow {
  WaitingRow(pid: Int)
}

/// Synchronize with the change that waits for our lock, not with a timer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting(
  db: pog.Connection,
) -> Result(pog.Returned(WaitingRow), pog.QueryError) {
  let decoder = {
    use pid <- decode.field(0, decode.int)
    decode.success(WaitingRow(pid:))
  }

  "-- Synchronize with the change that waits for our lock, not with a timer.
select pid from pg_stat_get_activity(null)
where pg_backend_pid() = any(pg_blocking_pids(pid))
limit 1;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
