//// This module contains the code to run the sql queries defined in
//// `./src/audit/list_actions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `list_actions` query
/// defined in `./src/audit/list_actions/sql/list_actions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListActionsRow {
  ListActionsRow(
    id: Int,
    actor: String,
    on_behalf_of: String,
    name: String,
    target: String,
    outcome: String,
    facts: String,
    created_at: Timestamp,
  )
}

/// The time is cast as in `list_events`: squirrel has no timestamptz.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_actions(
  db: pog.Connection,
  arg_1: Int,
  arg_2: Int,
) -> Result(pog.Returned(ListActionsRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    use actor <- decode.field(1, decode.string)
    use on_behalf_of <- decode.field(2, decode.string)
    use name <- decode.field(3, decode.string)
    use target <- decode.field(4, decode.string)
    use outcome <- decode.field(5, decode.string)
    use facts <- decode.field(6, decode.string)
    use created_at <- decode.field(7, pog.timestamp_decoder())
    decode.success(ListActionsRow(
      id:,
      actor:,
      on_behalf_of:,
      name:,
      target:,
      outcome:,
      facts:,
      created_at:,
    ))
  }

  "-- The time is cast as in `list_events`: squirrel has no timestamptz.
select
  id,
  actor,
  coalesce(on_behalf_of, '') as on_behalf_of,
  name,
  target,
  outcome,
  facts,
  created_at at time zone 'utc' as created_at
from audit.action
where id > $1
order by id
limit $2;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
