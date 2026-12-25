//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/choose_agent/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `find_agents` query
/// defined in `./src/skill_hub/choose_agent/sql/find_agents.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindAgentsRow {
  FindAgentsRow(
    conversation: String,
    scope: String,
    name: String,
    chosen_at: Timestamp,
  )
}

/// The agents of these conversations, and since when.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_agents(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(FindAgentsRow), pog.QueryError) {
  let decoder = {
    use conversation <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use chosen_at <- decode.field(3, pog.timestamp_decoder())
    decode.success(FindAgentsRow(conversation:, scope:, name:, chosen_at:))
  }

  "-- The agents of these conversations, and since when.
select conversation, scope, name, chosen_at at time zone 'utc' as chosen_at
from skill_hub.chosen_agent
where conversation = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A conversation has one agent for good.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_agent(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A conversation has one agent for good.
insert into skill_hub.chosen_agent (conversation, scope, name)
values ($1, $2, $3)
on conflict (conversation) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
