//// This module contains the code to run the sql queries defined in
//// `./src/rights/list_roles/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `find_scope` query
/// defined in `./src/rights/list_roles/sql/find_scope.sql`.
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
  scope: String,
) -> Result(pog.Returned(FindScopeRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(FindScopeRow(scope:))
  }

  "-- Whether this scope exists.
select scope from rights.scope where scope = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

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
