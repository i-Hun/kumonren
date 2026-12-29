//// This module contains the code to run the sql queries defined in
//// `./src/tasks/changes/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `attempt_change` query
/// defined in `./src/tasks/changes/sql/attempt_change.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AttemptChangeRow {
  AttemptChangeRow(task_id: String)
}

/// The standing card whose current attempt is this very turn of this session:
/// the agent's dispatched attempt, never a claim that a conversation made.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn attempt_change(
  db: pog.Connection,
  t_board_id: String,
  r_session_id: String,
  r_turn_id: String,
) -> Result(pog.Returned(AttemptChangeRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    decode.success(AttemptChangeRow(task_id:))
  }

  "-- The standing card whose current attempt is this very turn of this session:
-- the agent's dispatched attempt, never a claim that a conversation made.
select t.task_id
from tasks.thread_run r
join tasks.task t on t.task_id = r.task_id and t.claim_no = r.claim_no
join tasks.claim c on c.task_id = r.task_id and c.claim_no = r.claim_no
where t.board_id = $1 and r.session_id = $2 and r.turn_id = $3
  and c.opened and c.worker_id = 'agent/' || r.starter
  and t.change_standing is not null
  and t.status = 'running' and t.lease_until > clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(r_session_id))
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Only in the transaction that creates the card.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bind_standing(
  db: pog.Connection,
  board_id: String,
  arg_2: String,
  change_standing: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Only in the transaction that creates the card.
update tasks.task set change_standing = $3
where board_id = $1 and task_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(change_standing))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Once: a pinned or erased card is left alone.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn complete_change(
  db: pog.Connection,
  task_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Once: a pinned or erased card is left alone.
update tasks.task
set change_operation = $2, change_version = 0
where task_id = $1 and change_standing is not null and change_version is null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Already pinned or erased: leave it alone. The caller compares the pin with
/// what it reads back under the same task lock. A standing card pins itself.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pin_change(
  db: pog.Connection,
  task_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Already pinned or erased: leave it alone. The caller compares the pin with
-- what it reads back under the same task lock. A standing card pins itself.
update tasks.task
set change_operation = $2, change_version = 0
where task_id = $1 and change_version is null and change_standing is null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_change` query
/// defined in `./src/tasks/changes/sql/read_change.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadChangeRow {
  ReadChangeRow(
    task_id: String,
    change_operation: String,
    change_version: Int,
    change_state: String,
    change_standing: String,
    worker_id: String,
    model: Option(String),
  )
}

/// Pin names the card. Readers without a card must detect a second live pin,
/// never choose one by order. A standing card is found only by its name. The
/// worker belongs to the current attempt.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_change(
  db: pog.Connection,
  t_board_id: String,
  t_ask_id: String,
) -> Result(pog.Returned(ReadChangeRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use change_operation <- decode.field(1, decode.string)
    use change_version <- decode.field(2, decode.int)
    use change_state <- decode.field(3, decode.string)
    use change_standing <- decode.field(4, decode.string)
    use worker_id <- decode.field(5, decode.string)
    use model <- decode.field(6, decode.optional(decode.string))
    decode.success(ReadChangeRow(
      task_id:,
      change_operation:,
      change_version:,
      change_state:,
      change_standing:,
      worker_id:,
      model:,
    ))
  }

  "-- Pin names the card. Readers without a card must detect a second live pin,
-- never choose one by order. A standing card is found only by its name. The
-- worker belongs to the current attempt.
select t.task_id, coalesce(t.change_operation, '') as change_operation,
  coalesce(t.change_version, 0) as change_version, t.change_state,
  coalesce(t.change_standing, '') as change_standing,
  c.worker_id, c.model
from tasks.task t
join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
where t.board_id = $1
  and case when $2::text = ''
    then t.change_operation is not null and t.change_standing is null
    else t.task_id = $2
      and (t.change_operation is not null or t.change_standing is not null)
    end
  and t.status = 'running' and t.lease_until > clock_timestamp()
limit 2;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Advance once even for identical state: a successful CAS can permit an effect.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_change(
  db: pog.Connection,
  task_id: String,
  change_version: Int,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Advance once even for identical state: a successful CAS can permit an effect.
update tasks.task
set change_state = $3, change_version = change_version + 1
where task_id = $1 and change_version = $2 and change_operation is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(change_version))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
