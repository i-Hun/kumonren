//// This module contains the code to run the sql queries defined in
//// `./src/rights/list_managed/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_teams` query
/// defined in `./src/rights/list_managed/sql/list_teams.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListTeamsRow {
  ListTeamsRow(scope: String)
}

/// Every team of the installation, by name.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_teams(
  db: pog.Connection,
) -> Result(pog.Returned(ListTeamsRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(ListTeamsRow(scope:))
  }

  "-- Every team of the installation, by name.
select scope from rights.scope where scope <> 'company' order by scope;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
