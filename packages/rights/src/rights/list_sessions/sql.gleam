//// This module contains the code to run the sql queries defined in
//// `./src/rights/list_sessions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `addresses` query
/// defined in `./src/rights/list_sessions/sql/addresses.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AddressesRow {
  AddressesRow(session_id: String, person: String, scope: String, name: String)
}

/// Conversations without an owner belong to the local user under their id.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn addresses(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: String,
) -> Result(pog.Returned(AddressesRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use person <- decode.field(1, decode.string)
    use scope <- decode.field(2, decode.string)
    use name <- decode.field(3, decode.string)
    decode.success(AddressesRow(session_id:, person:, scope:, name:))
  }

  "-- Conversations without an owner belong to the local user under their id.
select chosen.id as session_id, coalesce(s.person, $2::text) as person,
       coalesce(s.team, '') as scope, coalesce(s.name, chosen.id) as name
from unnest($1::text[]) as chosen(id)
left join rights.session s on s.session_id = chosen.id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `named_team_sessions` query
/// defined in `./src/rights/list_sessions/sql/named_team_sessions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NamedTeamSessionsRow {
  NamedTeamSessionsRow(person: String, name: String, session_id: String)
}

/// Names are local to the person and team, never global.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn named_team_sessions(
  db: pog.Connection,
  team: String,
  arg_2: List(String),
) -> Result(pog.Returned(NamedTeamSessionsRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use session_id <- decode.field(2, decode.string)
    decode.success(NamedTeamSessionsRow(person:, name:, session_id:))
  }

  "-- Names are local to the person and team, never global.
select person, name, session_id
from rights.session
where team = $1 and name = any($2::text[]);
"
  |> pog.query
  |> pog.parameter(pog.text(team))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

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

/// A row you get from running the `of_team` query
/// defined in `./src/rights/list_sessions/sql/of_team.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OfTeamRow {
  OfTeamRow(session_id: String, name: String, team: Option(String))
}

/// The conversations of one person with the agent of this team.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn of_team(
  db: pog.Connection,
  person: String,
  arg_2: String,
) -> Result(pog.Returned(OfTeamRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use team <- decode.field(2, decode.optional(decode.string))
    decode.success(OfTeamRow(session_id:, name:, team:))
  }

  "-- The conversations of one person with the agent of this team.
select session_id, name, team
from rights.session
where person = $1 and team = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
