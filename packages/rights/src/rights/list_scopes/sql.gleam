//// This module contains the code to run the sql queries defined in
//// `./src/rights/list_scopes/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `held_by_people` query
/// defined in `./src/rights/list_scopes/sql/held_by_people.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HeldByPeopleRow {
  HeldByPeopleRow(person: String, scopes: List(String), roles: List(String))
}

/// The active roles in one row per person who has any.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn held_by_people(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(HeldByPeopleRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    use scopes <- decode.field(1, decode.list(decode.string))
    use roles <- decode.field(2, decode.list(decode.string))
    decode.success(HeldByPeopleRow(person:, scopes:, roles:))
  }

  "-- The active roles in one row per person who has any.
select latest.person,
       coalesce(array_agg(latest.scope order by latest.scope), '{}') as scopes,
       coalesce(array_agg(latest.role order by latest.scope), '{}') as roles
from (
  select distinct on (person, scope) person, scope, role
  from rights.role_change
  where person = any($1::text[])
  order by person, scope, change desc
) latest
where latest.role is not null
group by latest.person;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
