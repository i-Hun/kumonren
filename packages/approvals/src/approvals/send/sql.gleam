//// This module contains the code to run the sql queries defined in
//// `./src/approvals/send/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// The yes for a list becomes a yes for each of its calls, of the same person. It
/// lasts as long as the question could. One statement, because a transaction has
/// five seconds and a list may have a thousand calls.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn allow_calls(
  db: pog.Connection,
  arg_1: String,
  arg_2: List(String),
  arg_3: List(String),
  arg_4: List(String),
  arg_5: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The yes for a list becomes a yes for each of its calls, of the same person. It
-- lasts as long as the question could. One statement, because a transaction has
-- five seconds and a list may have a thousand calls.
insert into approvals.request (
  request_id,
  turn_id,
  tool,
  arguments,
  action_digest,
  approvers,
  state,
  decided_by,
  decided_at,
  created_at,
  expires_at
)
select
  call.id,
  turn_id,
  call.tool_name,
  call.input,
  call.digest,
  approvers,
  'approved',
  decided_by,
  decided_at,
  created_at,
  clock_timestamp() + (expires_at - created_at)
from approvals.request
cross join unnest($2::text[], $3::text[], $4::text[], $5::text[])
  as call (id, tool_name, input, digest)
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// One call of a plan gets a yes of its own when its turn has come. The person said
/// yes to the whole plan, and that lasts as long as the question could.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn allow_step(
  db: pog.Connection,
  request_id: String,
  turn_id: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- One call of a plan gets a yes of its own when its turn has come. The person said
-- yes to the whole plan, and that lasts as long as the question could.
insert into approvals.request (
  request_id,
  turn_id,
  tool,
  arguments,
  action_digest,
  approvers,
  state,
  decided_by,
  decided_at,
  created_at,
  expires_at
)
select
  $3,
  turn_id,
  $4,
  $5,
  $6,
  case when $7::boolean then array_remove(approvers, decided_by) else approvers end,
  case when $7 then 'open' else 'approved' end,
  case when $7 then null else decided_by end,
  case when $7 then null else decided_at end,
  created_at,
  decided_at + (expires_at - created_at)
from approvals.request
where request_id = $1 and turn_id = $2 and state = 'used'
  and clock_timestamp() < decided_at + (expires_at - created_at)
  and (not $7 or cardinality(array_remove(approvers, decided_by)) > 0)
on conflict (request_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.bool(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `earlier_unknown` query
/// defined in `./src/approvals/send/sql/earlier_unknown.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EarlierUnknownRow {
  EarlierUnknownRow(earlier_unknown: Bool)
}

/// Whether this turn has a send of one of these tools with no result, of another
/// call.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn earlier_unknown(
  db: pog.Connection,
  s_turn_id: String,
  arg_2: List(String),
  arg_3: String,
) -> Result(pog.Returned(EarlierUnknownRow), pog.QueryError) {
  let decoder = {
    use earlier_unknown <- decode.field(0, decode.bool)
    decode.success(EarlierUnknownRow(earlier_unknown:))
  }

  "-- Whether this turn has a send of one of these tools with no result, of another
-- call.
select exists (
  select 1
  from approvals.send s
  join approvals.request r on r.request_id = s.request_id
  where s.turn_id = $1 and r.tool = any($2) and s.request_id <> $3
    and s.result is null
) as earlier_unknown;
"
  |> pog.query
  |> pog.parameter(pog.text(s_turn_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_question` query
/// defined in `./src/approvals/send/sql/find_question.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindQuestionRow {
  FindQuestionRow(
    request_id: String,
    turn_id: String,
    tool: String,
    arguments: String,
    action_digest: String,
    state: String,
    expires_at: String,
    expired: Bool,
  )
}

/// Runs the `find_question` query
/// defined in `./src/approvals/send/sql/find_question.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_question(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindQuestionRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use turn_id <- decode.field(1, decode.string)
    use tool <- decode.field(2, decode.string)
    use arguments <- decode.field(3, decode.string)
    use action_digest <- decode.field(4, decode.string)
    use state <- decode.field(5, decode.string)
    use expires_at <- decode.field(6, decode.string)
    use expired <- decode.field(7, decode.bool)
    decode.success(FindQuestionRow(
      request_id:,
      turn_id:,
      tool:,
      arguments:,
      action_digest:,
      state:,
      expires_at:,
      expired:,
    ))
  }

  "select
  request_id,
  turn_id,
  tool,
  arguments,
  action_digest,
  state,
  to_char(expires_at at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
    as expires_at,
  expires_at <= clock_timestamp() as expired
from approvals.request
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_send` query
/// defined in `./src/approvals/send/sql/find_send.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindSendRow {
  FindSendRow(request_id: String, result: Option(String))
}

/// Runs the `find_send` query
/// defined in `./src/approvals/send/sql/find_send.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_send(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(FindSendRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use result <- decode.field(1, decode.optional(decode.string))
    decode.success(FindSendRow(request_id:, result:))
  }

  "select request_id, result
from approvals.send
where turn_id = $1 and call_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Written in the transaction that uses the yes, before anything is sent.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_send(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Written in the transaction that uses the yes, before anything is sent.
insert into approvals.send (turn_id, call_id, request_id)
values ($1, $2, $3);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `open_question` query
/// defined in `./src/approvals/send/sql/open_question.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpenQuestionRow {
  OpenQuestionRow(
    request_id: String,
    turn_id: String,
    tool: String,
    arguments: String,
    action_digest: String,
    state: String,
    expires_at: String,
    expired: Bool,
  )
}

/// The newest question of the turn that still takes an answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn open_question(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(OpenQuestionRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use turn_id <- decode.field(1, decode.string)
    use tool <- decode.field(2, decode.string)
    use arguments <- decode.field(3, decode.string)
    use action_digest <- decode.field(4, decode.string)
    use state <- decode.field(5, decode.string)
    use expires_at <- decode.field(6, decode.string)
    use expired <- decode.field(7, decode.bool)
    decode.success(OpenQuestionRow(
      request_id:,
      turn_id:,
      tool:,
      arguments:,
      action_digest:,
      state:,
      expires_at:,
      expired:,
    ))
  }

  "-- The newest question of the turn that still takes an answer.
select
  request_id,
  turn_id,
  tool,
  arguments,
  action_digest,
  state,
  to_char(expires_at at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
    as expires_at,
  expires_at <= clock_timestamp() as expired
from approvals.request
where turn_id = $1 and state = 'open' and expires_at > clock_timestamp()
order by created_at desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The first result stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn store_result(
  db: pog.Connection,
  turn_id: String,
  call_id: String,
  result: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The first result stays.
update approvals.send
set result = $3
where turn_id = $1 and call_id = $2 and result is null;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(call_id))
  |> pog.parameter(pog.text(result))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `unconfirmed` query
/// defined in `./src/approvals/send/sql/unconfirmed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UnconfirmedRow {
  UnconfirmedRow(pending: Int)
}

/// A tool result can be the engine's report of a lost HTTP reply. Only the
/// receipt tells us whether the receiver's answer was actually saved.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn unconfirmed(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(UnconfirmedRow), pog.QueryError) {
  let decoder = {
    use pending <- decode.field(0, decode.int)
    decode.success(UnconfirmedRow(pending:))
  }

  "-- A tool result can be the engine's report of a lost HTTP reply. Only the
-- receipt tells us whether the receiver's answer was actually saved.
select 1 as pending from approvals.send
where turn_id = $1 and result is null
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
