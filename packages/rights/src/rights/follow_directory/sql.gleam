//// This module contains the code to run the sql queries defined in
//// `./src/rights/follow_directory/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A team that is there already writes nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_team(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A team that is there already writes nothing.
insert into rights.scope (scope, created_by)
values ($1, $2)
on conflict (scope) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `roles_of` query
/// defined in `./src/rights/follow_directory/sql/roles_of.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RolesOfRow {
  RolesOfRow(
    person: String,
    scope: String,
    role: Option(String),
    changed_by: String,
    change: Int,
  )
}

/// The last change of the role of these people in every scope, and who made it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn roles_of(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(RolesOfRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use role <- decode.field(2, decode.optional(decode.string))
    use changed_by <- decode.field(3, decode.string)
    use change <- decode.field(4, decode.int)
    decode.success(RolesOfRow(person:, scope:, role:, changed_by:, change:))
  }

  "-- The last change of the role of these people in every scope, and who made it.
select distinct on (person, scope) person, scope, role, changed_by, change
from rights.role_change
where person = any($1::text[])
order by person, scope, change desc;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
