//// This module contains the code to run the sql queries defined in
//// `./src/rights/list_roles/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `list_changes` query
/// defined in `./src/rights/list_roles/sql/list_changes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListChangesRow {
  ListChangesRow(
    person: String,
    change: Int,
    role: Option(String),
    changed_by: String,
    changed_at: Timestamp,
  )
}

/// Every change of the roles in one scope.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_changes(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(ListChangesRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    use change <- decode.field(1, decode.int)
    use role <- decode.field(2, decode.optional(decode.string))
    use changed_by <- decode.field(3, decode.string)
    use changed_at <- decode.field(4, pog.timestamp_decoder())
    decode.success(ListChangesRow(
      person:,
      change:,
      role:,
      changed_by:,
      changed_at:,
    ))
  }

  "-- Every change of the roles in one scope.
select
  person,
  change,
  role,
  changed_by,
  changed_at at time zone 'utc' as changed_at
from rights.role_change
where scope = $1
order by person, change;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `writers` query
/// defined in `./src/rights/list_roles/sql/writers.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WritersRow {
  WritersRow(person: String)
}

/// Who has a role now that may write in this scope.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn writers(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(WritersRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    decode.success(WritersRow(person:))
  }

  "-- Who has a role now that may write in this scope.
select person
from (
  select distinct on (person) person, role
  from rights.role_change
  where scope = $1
  order by person, change desc
) latest
where role in ('member', 'lead')
order by person;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
