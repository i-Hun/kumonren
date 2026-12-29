//// This module contains the code to run the sql queries defined in
//// `./src/registry/skill_scopes/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_skill_scopes` query
/// defined in `./src/registry/skill_scopes/sql/list_skill_scopes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListSkillScopesRow {
  ListSkillScopesRow(scope: String)
}

/// Runs the `list_skill_scopes` query
/// defined in `./src/registry/skill_scopes/sql/list_skill_scopes.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_skill_scopes(
  db: pog.Connection,
) -> Result(pog.Returned(ListSkillScopesRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(ListSkillScopesRow(scope:))
  }

  "select distinct scope from registry.resource where kind = 'skill' order by scope;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
