//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/retirement/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `current_retirements` query
/// defined in `./src/skill_hub/retirement/sql/current_retirements.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CurrentRetirementsRow {
  CurrentRetirementsRow(scope: String, name: String, revision: Int)
}

/// Only the latest decision for the record holds.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn current_retirements(
  db: pog.Connection,
) -> Result(pog.Returned(CurrentRetirementsRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use revision <- decode.field(2, decode.int)
    decode.success(CurrentRetirementsRow(scope:, name:, revision:))
  }

  "-- Only the latest decision for the record holds.
select scope, name, revision
from (
  select distinct on (scope, name) scope, name, revision, retired
  from skill_hub.agent_retirement
  order by scope, name, revision desc
) latest
where retired;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `decide_retirement` query
/// defined in `./src/skill_hub/retirement/sql/decide_retirement.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn decide_retirement(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: Bool,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into skill_hub.agent_retirement (scope, name, revision, retired, actor)
values ($1, $2, $3, $4, $5);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.bool(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_retirements` query
/// defined in `./src/skill_hub/retirement/sql/list_retirements.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListRetirementsRow {
  ListRetirementsRow(
    revision: Int,
    retired: Bool,
    actor: String,
    changed_at: Timestamp,
  )
}

/// Newest first: the first row says whether the agent is retired now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_retirements(
  db: pog.Connection,
  scope: String,
  name: String,
) -> Result(pog.Returned(ListRetirementsRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    use retired <- decode.field(1, decode.bool)
    use actor <- decode.field(2, decode.string)
    use changed_at <- decode.field(3, pog.timestamp_decoder())
    decode.success(ListRetirementsRow(revision:, retired:, actor:, changed_at:))
  }

  "-- Newest first: the first row says whether the agent is retired now.
select revision, retired, actor, changed_at at time zone 'utc' as changed_at
from skill_hub.agent_retirement
where scope = $1 and name = $2
order by revision desc;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
