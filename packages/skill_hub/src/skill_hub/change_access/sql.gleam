//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/change_access/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Of two changes with one number only the first is written.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_change(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: Int,
  arg_5: Bool,
  arg_6: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Of two changes with one number only the first is written.
insert into skill_hub.access (
  scope,
  name,
  with_scope,
  change,
  given,
  changed_by
)
values ($1, $2, $3, $4, $5, $6)
on conflict (scope, name, with_scope, change) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.bool(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `last_change` query
/// defined in `./src/skill_hub/change_access/sql/last_change.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LastChangeRow {
  LastChangeRow(change: Int, given: Bool, changed_by: String)
}

/// What the last change says about this scope.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn last_change(
  db: pog.Connection,
  scope: String,
  name: String,
  with_scope: String,
) -> Result(pog.Returned(LastChangeRow), pog.QueryError) {
  let decoder = {
    use change <- decode.field(0, decode.int)
    use given <- decode.field(1, decode.bool)
    use changed_by <- decode.field(2, decode.string)
    decode.success(LastChangeRow(change:, given:, changed_by:))
  }

  "-- What the last change says about this scope.
select change, given, changed_by
from skill_hub.access
where scope = $1 and name = $2 and with_scope = $3
order by change desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.text(with_scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
