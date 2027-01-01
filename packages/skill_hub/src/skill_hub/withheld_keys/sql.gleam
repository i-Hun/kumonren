//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/withheld_keys/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `allow` query
/// defined in `./src/skill_hub/withheld_keys/sql/allow.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AllowRow {
  AllowRow(key: String)
}

/// Runs the `allow` query
/// defined in `./src/skill_hub/withheld_keys/sql/allow.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn allow(
  db: pog.Connection,
  key: String,
  scope: String,
  name: String,
) -> Result(pog.Returned(AllowRow), pog.QueryError) {
  let decoder = {
    use key <- decode.field(0, decode.string)
    decode.success(AllowRow(key:))
  }

  "delete from skill_hub.withheld_key
where key = $1 and scope = $2 and name = $3 returning key;
"
  |> pog.query
  |> pog.parameter(pog.text(key))
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `erase_person` query
/// defined in `./src/skill_hub/withheld_keys/sql/erase_person.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_person(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from skill_hub.withheld_key
where scope = 'personal/' || $1::text or (scope = 'personal' and name = $1);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_withheld` query
/// defined in `./src/skill_hub/withheld_keys/sql/list_withheld.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListWithheldRow {
  ListWithheldRow(key: String, scope: String, name: String)
}

/// Runs the `list_withheld` query
/// defined in `./src/skill_hub/withheld_keys/sql/list_withheld.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_withheld(
  db: pog.Connection,
) -> Result(pog.Returned(ListWithheldRow), pog.QueryError) {
  let decoder = {
    use key <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    decode.success(ListWithheldRow(key:, scope:, name:))
  }

  "select key, scope, name from skill_hub.withheld_key
order by key, scope, name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `of_agents` query
/// defined in `./src/skill_hub/withheld_keys/sql/of_agents.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OfAgentsRow {
  OfAgentsRow(key: String)
}

/// Runs the `of_agents` query
/// defined in `./src/skill_hub/withheld_keys/sql/of_agents.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn of_agents(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
) -> Result(pog.Returned(OfAgentsRow), pog.QueryError) {
  let decoder = {
    use key <- decode.field(0, decode.string)
    decode.success(OfAgentsRow(key:))
  }

  "select key from skill_hub.withheld_key
where (scope, name) in (select * from unnest($1::text[], $2::text[]));
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `withhold` query
/// defined in `./src/skill_hub/withheld_keys/sql/withhold.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WithholdRow {
  WithholdRow(key: String)
}

/// Runs the `withhold` query
/// defined in `./src/skill_hub/withheld_keys/sql/withhold.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn withhold(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(WithholdRow), pog.QueryError) {
  let decoder = {
    use key <- decode.field(0, decode.string)
    decode.success(WithholdRow(key:))
  }

  "insert into skill_hub.withheld_key (key, scope, name) values ($1, $2, $3)
on conflict do nothing returning key;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
