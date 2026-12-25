//// This module contains the code to run the sql queries defined in
//// `./src/rights/find_owner/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `find_name` query
/// defined in `./src/rights/find_owner/sql/find_name.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindNameRow {
  FindNameRow(name: String)
}

/// The name that the owner of a session gave it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_name(
  db: pog.Connection,
  session_id: String,
) -> Result(pog.Returned(FindNameRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(FindNameRow(name:))
  }

  "-- The name that the owner of a session gave it.
select name
from rights.session
where session_id = $1
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_owner` query
/// defined in `./src/rights/find_owner/sql/find_owner.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindOwnerRow {
  FindOwnerRow(person: String)
}

/// Whose conversation this session is.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_owner(
  db: pog.Connection,
  session_id: String,
) -> Result(pog.Returned(FindOwnerRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    decode.success(FindOwnerRow(person:))
  }

  "-- Whose conversation this session is.
select person
from rights.session
where session_id = $1
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_team` query
/// defined in `./src/rights/find_owner/sql/find_team.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindTeamRow {
  FindTeamRow(team: Option(String))
}

/// The team of a session; none for a personal conversation.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_team(
  db: pog.Connection,
  session_id: String,
) -> Result(pog.Returned(FindTeamRow), pog.QueryError) {
  let decoder = {
    use team <- decode.field(0, decode.optional(decode.string))
    decode.success(FindTeamRow(team:))
  }

  "-- The team of a session; none for a personal conversation.
select team
from rights.session
where session_id = $1
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `team_sessions` query
/// defined in `./src/rights/find_owner/sql/team_sessions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TeamSessionsRow {
  TeamSessionsRow(person: String, session_id: String)
}

/// Every conversation with an agent of this team, with its owner.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn team_sessions(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(TeamSessionsRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    decode.success(TeamSessionsRow(person:, session_id:))
  }

  "-- Every conversation with an agent of this team, with its owner.
select person, session_id
from rights.session
where team = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
