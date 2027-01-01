//// This module contains the code to run the sql queries defined in
//// `./test/sessions/forced_end/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// As if the turn had ended an hour ago.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_finish(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- As if the turn had ended an hour ago.
update sessions.turn set finished_at = clock_timestamp() - interval '1 hour'
where turn_id = $1 and state <> 'running';
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// As if the turn had begun two hours ago and its last claim had ended an hour
/// ago.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_lease(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- As if the turn had begun two hours ago and its last claim had ended an hour
-- ago.
update sessions.turn
set created_at = clock_timestamp() - interval '2 hours',
  lease_expires_at = clock_timestamp() - interval '1 hour'
where turn_id = $1 and claim_key is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// As if the connector had asked last two minutes earlier.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_machine(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- As if the connector had asked last two minutes earlier.
update sessions.machine set seen_at = seen_at - interval '2 minutes'
where machine_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// As if the operation had been admitted an hour ago.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_operation(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- As if the operation had been admitted an hour ago.
update sessions.sandbox_operation
set admitted_at = clock_timestamp() - interval '1 hour'
where operation_id = lower($1);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Frees the sandbox "local" from the turns that earlier tests left running.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn end_local_turns(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Frees the sandbox \"local\" from the turns that earlier tests left running.
update sessions.turn
set state = 'failed', failure_code = 'forced', finished_at = clock_timestamp()
where state = 'running' and sandbox_name = 'local';
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Move the database deadline instead of sleeping through the silence window.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn expire_lease(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Move the database deadline instead of sleeping through the silence window.
update sessions.turn set lease_expires_at = clock_timestamp()
where turn_id = $1 and state = 'running' and claim_key is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Move the database deadline instead of waiting for an abandoned call.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn expire_machine(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Move the database deadline instead of waiting for an abandoned call.
update sessions.machine_call set deadline = clock_timestamp()
where delivery_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Ends a turn without the decisions, so only the table can refuse it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn force_end(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Ends a turn without the decisions, so only the table can refuse it.
update sessions.turn
set
  state = $2,
  failure_code = case when $2 = 'failed' then 'forced' end,
  finished_at = clock_timestamp()
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A turn claimed before turns had sandbox names, as an upgrade leaves it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_sandbox(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A turn claimed before turns had sandbox names, as an upgrade leaves it.
update sessions.turn set sandbox_name = null
where turn_id = $1 and claim_key is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// As if so many seconds had passed since the turn ended and its mailboxes were
/// last taken.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pass_time(
  db: pog.Connection,
  turn_id: String,
  arg_2: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- As if so many seconds had passed since the turn ended and its mailboxes were
-- last taken.
with ended as (
  update sessions.turn
  set finished_at = finished_at - make_interval(secs => $2)
  where turn_id = $1
)
update sessions.script_mailbox
set next_attempt_at = next_attempt_at - make_interval(secs => $2)
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// No use case changes the sandbox of a session. A test does, to show that a
/// claimed turn does not follow it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn rename_session(
  db: pog.Connection,
  arg_1: String,
  sandbox_name: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- No use case changes the sandbox of a session. A test does, to show that a
-- claimed turn does not follow it.
update sessions.session set sandbox_name = $2 where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(sandbox_name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
