//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/list_access/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `list_changes` query
/// defined in `./src/skill_hub/list_access/sql/list_changes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListChangesRow {
  ListChangesRow(
    with_scope: String,
    change: Int,
    given: Bool,
    changed_by: String,
    changed_at: Timestamp,
  )
}

/// Every change of the access to one skill.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_changes(
  db: pog.Connection,
  scope: String,
  name: String,
) -> Result(pog.Returned(ListChangesRow), pog.QueryError) {
  let decoder = {
    use with_scope <- decode.field(0, decode.string)
    use change <- decode.field(1, decode.int)
    use given <- decode.field(2, decode.bool)
    use changed_by <- decode.field(3, decode.string)
    use changed_at <- decode.field(4, pog.timestamp_decoder())
    decode.success(ListChangesRow(
      with_scope:,
      change:,
      given:,
      changed_by:,
      changed_at:,
    ))
  }

  "-- Every change of the access to one skill.
select
  with_scope,
  change,
  given,
  changed_by,
  changed_at at time zone 'utc' as changed_at
from skill_hub.access
where scope = $1 and name = $2
order by with_scope, change;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
