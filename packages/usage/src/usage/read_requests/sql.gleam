//// This module contains the code to run the sql queries defined in
//// `./src/usage/read_requests/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `charged_attempt` query
/// defined in `./src/usage/read_requests/sql/charged_attempt.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ChargedAttemptRow {
  ChargedAttemptRow(request_id: String, input_tokens: Int, output_tokens: Int)
}

/// Only a paid attempt can supply usage when the saved answer is missing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn charged_attempt(
  db: pog.Connection,
  r_turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(ChargedAttemptRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use input_tokens <- decode.field(1, decode.int)
    use output_tokens <- decode.field(2, decode.int)
    decode.success(ChargedAttemptRow(request_id:, input_tokens:, output_tokens:))
  }

  "-- Only a paid attempt can supply usage when the saved answer is missing.
select r.request_id, c.input_tokens, c.output_tokens
from usage.reservation r
join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1
  and (r.request_id = $2 or (
    starts_with(r.request_id, $2 || '/')
    and substring(r.request_id from length($2) + 2) ~ '^[0-9]+$'
  ))
order by r.created_at, r.request_id
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `operation_recorded` query
/// defined in `./src/usage/read_requests/sql/operation_recorded.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OperationRecordedRow {
  OperationRecordedRow(recorded: Bool)
}

/// Whether the hub named the purpose of this request, sent or not.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn operation_recorded(
  db: pog.Connection,
  request_id: String,
) -> Result(pog.Returned(OperationRecordedRow), pog.QueryError) {
  let decoder = {
    use recorded <- decode.field(0, decode.bool)
    decode.success(OperationRecordedRow(recorded:))
  }

  "-- Whether the hub named the purpose of this request, sent or not.
select exists (
  select 1 from usage.model_operation where request_id = $1
) as recorded;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `operations` query
/// defined in `./src/usage/read_requests/sql/operations.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OperationsRow {
  OperationsRow(
    request_id: String,
    purpose: String,
    source: String,
    model: String,
    actual_model: String,
    cost_micro: Int,
    held_micro: Int,
  )
}

/// Only reservations count, a refused one without an amount. A held amount is not
/// a known price or an answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn operations(
  db: pog.Connection,
  o_scope: String,
) -> Result(pog.Returned(OperationsRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use purpose <- decode.field(1, decode.string)
    use source <- decode.field(2, decode.string)
    use model <- decode.field(3, decode.string)
    use actual_model <- decode.field(4, decode.string)
    use cost_micro <- decode.field(5, decode.int)
    use held_micro <- decode.field(6, decode.int)
    decode.success(OperationsRow(
      request_id:,
      purpose:,
      source:,
      model:,
      actual_model:,
      cost_micro:,
      held_micro:,
    ))
  }

  "-- Only reservations count, a refused one without an amount. A held amount is not
-- a known price or an answer.
select o.request_id, o.purpose, o.source, o.model,
  coalesce((array_agg(c.model_actual order by r.created_at desc, r.request_id desc)
    filter (where c.model_actual is not null))[1], '') as actual_model,
  coalesce(sum(c.cost_micro), -1)::bigint as cost_micro,
  sum(
    case
      when c.cost_micro is null and r.state <> 'released' then r.maximum_micro
      else 0
    end
  )::bigint as held_micro
from usage.model_operation o
join usage.reservation r on
  split_part(r.request_id, '/', 1) || '/' || split_part(r.request_id, '/', 2) = o.request_id
  -- A request outside a turn is billed under its own name, with its retries.
  or r.turn_id = o.request_id
left join usage.charge c on c.request_id = r.request_id
where o.scope = $1 and (r.state <> 'released' or r.sent_at is not null)
group by o.request_id
order by o.created_at desc, o.request_id desc limit 50;
"
  |> pog.query
  |> pog.parameter(pog.text(o_scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `record_operation` query
/// defined in `./src/usage/read_requests/sql/record_operation.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn record_operation(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into usage.model_operation (scope, purpose, request_id, source, model)
values ($1, $2, $3, $4, $5) on conflict (request_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `requests_of_turns` query
/// defined in `./src/usage/read_requests/sql/requests_of_turns.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RequestsOfTurnsRow {
  RequestsOfTurnsRow(request_id: String)
}

/// The requests that these turns paid for.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn requests_of_turns(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(RequestsOfTurnsRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(RequestsOfTurnsRow(request_id:))
  }

  "-- The requests that these turns paid for.
select request_id
from usage.reservation
where turn_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sent_of_turn` query
/// defined in `./src/usage/read_requests/sql/sent_of_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SentOfTurnRow {
  SentOfTurnRow(request_id: String)
}

/// Also the sent requests that their provider refused.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sent_of_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(SentOfTurnRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(SentOfTurnRow(request_id:))
  }

  "-- Also the sent requests that their provider refused.
select request_id
from usage.reservation
where turn_id = $1
  and (state in ('sent', 'settled') or (state = 'released' and sent_at is not null));
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
