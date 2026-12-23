//// This module contains the code to run the sql queries defined in
//// `./src/registry/change_state/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The rules decided already; the earlier state here only protects the row from
/// a defect in them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_state(
  db: pog.Connection,
  scope: String,
  kind: String,
  name: String,
  version: Int,
  arg_5: String,
  arg_6: String,
  arg_7: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The rules decided already; the earlier state here only protects the row from
-- a defect in them.
update registry.resource_version
set state = $6, changed_by = $7, changed_at = clock_timestamp()
where scope = $1 and kind = $2 and name = $3 and version = $4
  and state = $5;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.int(version))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
