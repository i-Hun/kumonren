//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_cards` query
/// defined in `./src/skill_hub/sql/find_cards.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindCardsRow {
  FindCardsRow(sha256: String, name: String, description: String)
}

/// The cards of those texts that passed the check.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_cards(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(FindCardsRow), pog.QueryError) {
  let decoder = {
    use sha256 <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use description <- decode.field(2, decode.string)
    decode.success(FindCardsRow(sha256:, name:, description:))
  }

  "-- The cards of those texts that passed the check.
select sha256, name, description
from skill_hub.card
where sha256 = any($1);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_shared` query
/// defined in `./src/skill_hub/sql/list_shared.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListSharedRow {
  ListSharedRow(scope: String, name: String)
}

/// Skills of other scopes that one of these scopes may use now. Squirrel takes
/// a column of a view for one that may be null, so the names come from the table.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_shared(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ListSharedRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    decode.success(ListSharedRow(scope:, name:))
  }

  "-- Skills of other scopes that one of these scopes may use now. Squirrel takes
-- a column of a view for one that may be null, so the names come from the table.
select distinct a.scope, a.name
from skill_hub.access a
join skill_hub.shared s
  on s.scope = a.scope and s.name = a.name and s.with_scope = a.with_scope
where s.with_scope = any($1);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
