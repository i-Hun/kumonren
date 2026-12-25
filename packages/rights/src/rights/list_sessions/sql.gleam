//// This module contains the code to run the sql queries defined in
//// `./src/rights/list_sessions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `of_all` query
/// defined in `./src/rights/list_sessions/sql/of_all.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OfAllRow {
  OfAllRow(
    person: String,
    session_id: String,
    name: String,
    team: Option(String),
  )
}

/// The conversations of everybody, with their person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn of_all(
  db: pog.Connection,
) -> Result(pog.Returned(OfAllRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use team <- decode.field(3, decode.optional(decode.string))
    decode.success(OfAllRow(person:, session_id:, name:, team:))
  }

  "-- The conversations of everybody, with their person.
select person, session_id, name, team
from rights.session;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `of_person` query
/// defined in `./src/rights/list_sessions/sql/of_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OfPersonRow {
  OfPersonRow(session_id: String, name: String, team: Option(String))
}

/// The conversations of one person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn of_person(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(OfPersonRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use team <- decode.field(2, decode.optional(decode.string))
    decode.success(OfPersonRow(session_id:, name:, team:))
  }

  "-- The conversations of one person.
select session_id, name, team
from rights.session
where person = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
