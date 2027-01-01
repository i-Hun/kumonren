//// This module contains the code to run the sql queries defined in
//// `./src/approvals/rules/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `all_waiting` query
/// defined in `./src/approvals/rules/sql/all_waiting.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AllWaitingRow {
  AllWaitingRow(
    request_id: String,
    turn_id: String,
    tool: String,
    arguments: String,
    approvers: List(String),
    expires_at: String,
  )
}

/// Every open question with who may answer it, the newest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn all_waiting(
  db: pog.Connection,
) -> Result(pog.Returned(AllWaitingRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use turn_id <- decode.field(1, decode.string)
    use tool <- decode.field(2, decode.string)
    use arguments <- decode.field(3, decode.string)
    use approvers <- decode.field(4, decode.list(decode.string))
    use expires_at <- decode.field(5, decode.string)
    decode.success(AllWaitingRow(
      request_id:,
      turn_id:,
      tool:,
      arguments:,
      approvers:,
      expires_at:,
    ))
  }

  "-- Every open question with who may answer it, the newest first.
select
  request_id,
  turn_id,
  tool,
  arguments,
  approvers,
  to_char(expires_at at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
    as expires_at
from approvals.request
where state = 'open' and expires_at > now()
order by created_at desc
limit 200;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `asked` query
/// defined in `./src/approvals/rules/sql/asked.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AskedRow {
  AskedRow(approvers: List(String))
}

/// Runs the `asked` query
/// defined in `./src/approvals/rules/sql/asked.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn asked(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(AskedRow), pog.QueryError) {
  let decoder = {
    use approvers <- decode.field(0, decode.list(decode.string))
    decode.success(AskedRow(approvers:))
  }

  "select approvers
from approvals.request
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `automatically_answered` query
/// defined in `./src/approvals/rules/sql/automatically_answered.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AutomaticallyAnsweredRow {
  AutomaticallyAnsweredRow(automatic: Bool)
}

/// Serialize with a new decision, withdrawal or use of the same question.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn automatically_answered(
  db: pog.Connection,
  request_id: String,
  arg_2: String,
) -> Result(pog.Returned(AutomaticallyAnsweredRow), pog.QueryError) {
  let decoder = {
    use automatic <- decode.field(0, decode.bool)
    decode.success(AutomaticallyAnsweredRow(automatic:))
  }

  "-- Serialize with a new decision, withdrawal or use of the same question.
select coalesce(decided_by = $2::text, false) as automatic
from approvals.request
where request_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `delete_rule` query
/// defined in `./src/approvals/rules/sql/delete_rule.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_rule(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from approvals.rule
where tool = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Hold exact and wildcard rules, including absent rules, for the transaction.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_rules(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Hold exact and wildcard rules, including absent rules, for the transaction.
lock table approvals.rule in share mode;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_rules` query
/// defined in `./src/approvals/rules/sql/list_rules.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListRulesRow {
  ListRulesRow(tool: String, approvers: List(String))
}

/// Runs the `list_rules` query
/// defined in `./src/approvals/rules/sql/list_rules.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_rules(
  db: pog.Connection,
) -> Result(pog.Returned(ListRulesRow), pog.QueryError) {
  let decoder = {
    use tool <- decode.field(0, decode.string)
    use approvers <- decode.field(1, decode.list(decode.string))
    decode.success(ListRulesRow(tool:, approvers:))
  }

  "select tool, approvers
from approvals.rule
order by tool;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `put_rule` query
/// defined in `./src/approvals/rules/sql/put_rule.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn put_rule(
  db: pog.Connection,
  arg_1: String,
  arg_2: List(String),
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into approvals.rule (tool, approvers, changed_by)
values ($1, $2, $3)
on conflict (tool) do update
set approvers = excluded.approvers,
  changed_by = excluded.changed_by,
  changed_at = clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `require_human` query
/// defined in `./src/approvals/rules/sql/require_human.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RequireHumanRow {
  RequireHumanRow(eligible: Bool)
}

/// Preserve the original people and deadline. An unanswered question or an
/// unused automatic answer can still be decided by one of those people.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn require_human(
  db: pog.Connection,
  request_id: String,
  q_decided_by: String,
) -> Result(pog.Returned(RequireHumanRow), pog.QueryError) {
  let decoder = {
    use eligible <- decode.field(0, decode.bool)
    decode.success(RequireHumanRow(eligible:))
  }

  "-- Preserve the original people and deadline. An unanswered question or an
-- unused automatic answer can still be decided by one of those people.
with question as (
  select request_id, state, decided_by, array_remove(approvers, $2::text) as humans
  from approvals.request
  where request_id = $1
  for update
), changed as (
  update approvals.request as r
  set approvers = q.humans,
    state = case when q.decided_by = $2 then 'open' else r.state end,
    decided_by = nullif(r.decided_by, $2),
    decided_at = case when q.decided_by = $2 then null else r.decided_at end
  from question as q
  where r.request_id = q.request_id
    and $2 = any (r.approvers)
    and q.state in ('open', 'approved')
    and cardinality(q.humans) > 0
)
select coalesce((select cardinality(humans) > 0 from question), false) as eligible;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.parameter(pog.text(q_decided_by))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting_for` query
/// defined in `./src/approvals/rules/sql/waiting_for.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingForRow {
  WaitingForRow(
    request_id: String,
    turn_id: String,
    tool: String,
    arguments: String,
    action_digest: String,
    expires_at: String,
    cursor_time: String,
  )
}

/// The open questions that this person may answer, the oldest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_for(
  db: pog.Connection,
  any: String,
  arg_2: String,
  arg_3: String,
  arg_4: Int,
) -> Result(pog.Returned(WaitingForRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use turn_id <- decode.field(1, decode.string)
    use tool <- decode.field(2, decode.string)
    use arguments <- decode.field(3, decode.string)
    use action_digest <- decode.field(4, decode.string)
    use expires_at <- decode.field(5, decode.string)
    use cursor_time <- decode.field(6, decode.string)
    decode.success(WaitingForRow(
      request_id:,
      turn_id:,
      tool:,
      arguments:,
      action_digest:,
      expires_at:,
      cursor_time:,
    ))
  }

  "-- The open questions that this person may answer, the oldest first.
select
  request_id,
  turn_id,
  tool,
  arguments,
  action_digest,
  to_char(expires_at at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
    as expires_at,
  to_char(created_at at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
    as cursor_time
from approvals.request
where $1 = any (approvers) and state = 'open' and expires_at > clock_timestamp()
  and (created_at, request_id) >
    (coalesce(nullif($2::text, '')::timestamptz, '-infinity'::timestamptz), $3::text)
order by created_at, request_id
limit $4;
"
  |> pog.query
  |> pog.parameter(pog.text(any))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
