//// This module contains the code to run the sql queries defined in
//// `./src/audit/list_actions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `exact_actions` query
/// defined in `./src/audit/list_actions/sql/exact_actions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ExactActionsRow {
  ExactActionsRow(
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

/// The complete log for one exact action and target, within the caller's view.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn exact_actions(
  db: pog.Connection,
  name: String,
  target: String,
  actor: String,
  arg_4: String,
  outcome: String,
) -> Result(pog.Returned(ExactActionsRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    use actor <- decode.field(1, decode.string)
    use on_behalf_of <- decode.field(2, decode.string)
    use name <- decode.field(3, decode.string)
    use target <- decode.field(4, decode.string)
    use outcome <- decode.field(5, decode.string)
    use facts <- decode.field(6, decode.string)
    use created_at <- decode.field(7, pog.timestamp_decoder())
    decode.success(ExactActionsRow(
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

  "-- The complete log for one exact action and target, within the caller's view.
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
where name = $1 and target = $2 and actor = $3
  and on_behalf_of is not distinct from nullif($4, '') and outcome = $5
order by id desc;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.text(target))
  |> pog.parameter(pog.text(actor))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(outcome))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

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

/// A row you get from running the `task_history` query
/// defined in `./src/audit/list_actions/sql/task_history.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TaskHistoryRow {
  TaskHistoryRow(
    id: Int,
    actor: String,
    on_behalf_of: String,
    name: String,
    target: String,
    outcome: String,
    facts: String,
    at: Int,
  )
}

/// The newest entries of one target that name this board.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn task_history(
  db: pog.Connection,
  target: String,
  arg_2: String,
) -> Result(pog.Returned(TaskHistoryRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    use actor <- decode.field(1, decode.string)
    use on_behalf_of <- decode.field(2, decode.string)
    use name <- decode.field(3, decode.string)
    use target <- decode.field(4, decode.string)
    use outcome <- decode.field(5, decode.string)
    use facts <- decode.field(6, decode.string)
    use at <- decode.field(7, decode.int)
    decode.success(TaskHistoryRow(
      id:,
      actor:,
      on_behalf_of:,
      name:,
      target:,
      outcome:,
      facts:,
      at:,
    ))
  }

  "-- The newest entries of one target that name this board.
select
  id,
  actor,
  coalesce(on_behalf_of, '') as on_behalf_of,
  name,
  target,
  outcome,
  facts,
  extract(epoch from created_at)::bigint as at
from audit.action
where target = $1 and facts ->> 'board' = $2
order by id desc
limit 200;
"
  |> pog.query
  |> pog.parameter(pog.text(target))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
