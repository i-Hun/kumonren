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

/// A row you get from running the `find_right` query
/// defined in `./src/rights/find_owner/sql/find_right.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindRightRow {
  FindRightRow(
    person: String,
    team: Option(String),
    scope: Option(String),
    role: Option(String),
  )
}

/// Whose conversation a session is, its team, and the role that this person has
/// now in every scope: one row for each scope, or one without a scope. A session
/// that nobody started here belongs to the person $2 and to no team.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_right(
  db: pog.Connection,
  s_ession_id: String,
  arg_2: String,
) -> Result(pog.Returned(FindRightRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    use team <- decode.field(1, decode.optional(decode.string))
    use scope <- decode.field(2, decode.optional(decode.string))
    use role <- decode.field(3, decode.optional(decode.string))
    decode.success(FindRightRow(person:, team:, scope:, role:))
  }

  "-- Whose conversation a session is, its team, and the role that this person has
-- now in every scope: one row for each scope, or one without a scope. A session
-- that nobody started here belongs to the person $2 and to no team.
select
  coalesce(s.person, $2::text) as person,
  s.team,
  held.scope,
  held.role
from (values (1)) one
left join rights.session s on s.session_id = $1
left join lateral (
  select distinct on (r.scope) r.scope, r.role
  from rights.role_change r
  where r.person = coalesce(s.person, $2::text)
  order by r.scope, r.change desc
) held on true;
"
  |> pog.query
  |> pog.parameter(pog.text(s_ession_id))
  |> pog.parameter(pog.text(arg_2))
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
