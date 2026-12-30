//// This module contains the code to run the sql queries defined in
//// `./src/rights/team_profile/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `read_profiles` query
/// defined in `./src/rights/team_profile/sql/read_profiles.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadProfilesRow {
  ReadProfilesRow(scope: String, name: String, mark: String)
}

/// Runs the `read_profiles` query
/// defined in `./src/rights/team_profile/sql/read_profiles.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_profiles(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ReadProfilesRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use mark <- decode.field(2, decode.string)
    decode.success(ReadProfilesRow(scope:, name:, mark:))
  }

  "select scope, name, mark
from rights.team_profile
where scope = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `save_profile` query
/// defined in `./src/rights/team_profile/sql/save_profile.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_profile(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into rights.team_profile (scope, name, mark)
values ($1, $2, $3)
on conflict (scope) do update set name = excluded.name, mark = excluded.mark;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
