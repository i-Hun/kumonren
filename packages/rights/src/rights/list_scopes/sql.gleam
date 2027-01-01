//// This module contains the code to run the sql queries defined in
//// `./src/rights/list_scopes/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `held_by_people` query
/// defined in `./src/rights/list_scopes/sql/held_by_people.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HeldByPeopleRow {
  HeldByPeopleRow(person: String, scope: String, role: Option(String))
}

/// The last change of the role of each of these people in every scope. No role:
/// out.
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
    use scope <- decode.field(1, decode.string)
    use role <- decode.field(2, decode.optional(decode.string))
    decode.success(HeldByPeopleRow(person:, scope:, role:))
  }

  "-- The last change of the role of each of these people in every scope. No role:
-- out.
select distinct on (person, scope) person, scope, role
from rights.role_change
where person = any($1::text[])
order by person, scope, change desc;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
