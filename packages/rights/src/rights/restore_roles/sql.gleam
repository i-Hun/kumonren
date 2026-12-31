//// This module contains the code to run the sql queries defined in
//// `./src/rights/restore_roles/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `current_roles` query
/// defined in `./src/rights/restore_roles/sql/current_roles.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CurrentRolesRow {
  CurrentRolesRow(scope: String, person: String, role: Option(String))
}

/// The role that every person has now, by scope and person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn current_roles(
  db: pog.Connection,
) -> Result(pog.Returned(CurrentRolesRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use person <- decode.field(1, decode.string)
    use role <- decode.field(2, decode.optional(decode.string))
    decode.success(CurrentRolesRow(scope:, person:, role:))
  }

  "-- The role that every person has now, by scope and person.
select r.scope, r.person, r.role
from rights.role_change r
where r.role is not null
  and not exists (
    select 1
    from rights.role_change later
    where later.scope = r.scope and later.person = r.person
      and later.change > r.change
  )
order by r.scope, r.person;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `limit_roles` query
/// defined in `./src/rights/restore_roles/sql/limit_roles.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LimitRolesRow {
  LimitRolesRow(scope: String, person: String, role: String)
}

/// Withdraws every role that is not among the kept ones, and lowers a lead or an
/// operator who is kept as less. Nothing is granted or raised.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn limit_roles(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
  arg_3: List(String),
  arg_4: String,
) -> Result(pog.Returned(LimitRolesRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use person <- decode.field(1, decode.string)
    use role <- decode.field(2, decode.string)
    decode.success(LimitRolesRow(scope:, person:, role:))
  }

  "-- Withdraws every role that is not among the kept ones, and lowers a lead or an
-- operator who is kept as less. Nothing is granted or raised.
insert into rights.role_change (scope, person, change, role, changed_by)
select r.scope, r.person, r.change + 1,
  case
    when k.role = 'member' and r.scope <> 'company' then k.role
    when k.role in ('auditor', 'operator') and r.scope = 'company' then k.role
  end,
  $4::text
from rights.role_change r
left join unnest($1::text[], $2::text[], $3::text[]) as k(scope, person, role)
  on k.scope = r.scope and k.person = r.person
where r.role is not null
  and not exists (
    select 1
    from rights.role_change later
    where later.scope = r.scope and later.person = r.person
      and later.change > r.change
  )
  and (
    k.role is null
    or (r.role = 'lead' and k.role <> 'lead')
    or (r.role = 'operator' and k.role = 'auditor')
  )
returning scope, person, coalesce(role, '') as role;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
