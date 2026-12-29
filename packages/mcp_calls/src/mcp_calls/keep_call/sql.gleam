//// This module contains the code to run the sql queries defined in
//// `./src/mcp_calls/keep_call/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `allow_call` query
/// defined in `./src/mcp_calls/keep_call/sql/allow_call.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AllowCallRow {
  AllowCallRow(call_id: String)
}

/// The hub resolves the list independently before allowing this exact action.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn allow_call(
  db: pog.Connection,
  turn_id: String,
  call_id: String,
  digest: String,
) -> Result(pog.Returned(AllowCallRow), pog.QueryError) {
  let decoder = {
    use call_id <- decode.field(0, decode.string)
    decode.success(AllowCallRow(call_id:))
  }

  "-- The hub resolves the list independently before allowing this exact action.
update mcp_calls.call
set allowed_at = clock_timestamp()
where turn_id = $1 and call_id = $2 and digest = $3
  and allowed_at is null and result is null
returning call_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(call_id))
  |> pog.parameter(pog.text(digest))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `close_call` query
/// defined in `./src/mcp_calls/keep_call/sql/close_call.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CloseCallRow {
  CloseCallRow(call_id: String)
}

/// Only a call that the hub did not let through.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_call(
  db: pog.Connection,
  turn_id: String,
  call_id: String,
  result: String,
) -> Result(pog.Returned(CloseCallRow), pog.QueryError) {
  let decoder = {
    use call_id <- decode.field(0, decode.string)
    decode.success(CloseCallRow(call_id:))
  }

  "-- Only a call that the hub did not let through.
update mcp_calls.call
set result = $3
where turn_id = $1 and call_id = $2 and allowed_at is null and result is null
returning call_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(call_id))
  |> pog.parameter(pog.text(result))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `completion` query
/// defined in `./src/mcp_calls/keep_call/sql/completion.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CompletionRow {
  CompletionRow(completed: Bool)
}

/// Recovery needs the action, not the route or plan suffix, and never the answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn completion(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(CompletionRow), pog.QueryError) {
  let decoder = {
    use completed <- decode.field(0, decode.bool)
    decode.success(CompletionRow(completed:))
  }

  "-- Recovery needs the action, not the route or plan suffix, and never the answer.
select result is not null and split_part(digest, ':', 1) = $3::text as completed
from mcp_calls.call
where turn_id = $1 and call_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_call` query
/// defined in `./src/mcp_calls/keep_call/sql/find_call.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindCallRow {
  FindCallRow(digest: String, result: Option(String))
}

/// Runs the `find_call` query
/// defined in `./src/mcp_calls/keep_call/sql/find_call.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_call(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
) -> Result(pog.Returned(FindCallRow), pog.QueryError) {
  let decoder = {
    use digest <- decode.field(0, decode.string)
    use result <- decode.field(1, decode.optional(decode.string))
    decode.success(FindCallRow(digest:, result:))
  }

  "select digest, result
from mcp_calls.call
where turn_id = $1 and call_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The answer to a call that a person allowed. Its record is elsewhere; here is what
/// the server showed.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_answer(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The answer to a call that a person allowed. Its record is elsewhere; here is what
-- the server showed.
insert into mcp_calls.call
  (turn_id, call_id, digest, session_id, tool, address, allowed_at, result)
values (
  $1, $2, $3, nullif($4::text, ''), $5, nullif($6::text, ''),
  clock_timestamp(), $7
)
on conflict do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_answers` query
/// defined in `./src/mcp_calls/keep_call/sql/list_answers.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListAnswersRow {
  ListAnswersRow(address: Option(String), result: Option(String))
}

/// The last answers of the tools of one server in a conversation, and the address
/// that each of them opened.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_answers(
  db: pog.Connection,
  session_id: String,
  arg_2: String,
) -> Result(pog.Returned(ListAnswersRow), pog.QueryError) {
  let decoder = {
    use address <- decode.field(0, decode.optional(decode.string))
    use result <- decode.field(1, decode.optional(decode.string))
    decode.success(ListAnswersRow(address:, result:))
  }

  "-- The last answers of the tools of one server in a conversation, and the address
-- that each of them opened.
select address, result
from mcp_calls.call
where session_id = $1 and split_part(tool, '/', 1) = $2
  and allowed_at is not null and result is not null
order by created_at desc
limit 200;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_turn` query
/// defined in `./src/mcp_calls/keep_call/sql/lock_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockTurnRow {
  LockTurnRow(locked: Int)
}

/// One new call at a time in a turn, until the end of the transaction.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_turn(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockTurnRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.int)
    decode.success(LockTurnRow(locked:))
  }

  "-- One new call at a time in a turn, until the end of the transaction.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('mcp_calls.turn:' || $1::text, 0));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `start_call` query
/// defined in `./src/mcp_calls/keep_call/sql/start_call.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type StartCallRow {
  StartCallRow(call_id: String)
}

/// No row when this call was started before, or when the turn has made as many calls
/// of this tool as it may. 0 is no limit. A limit holds under `lock_turn`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn start_call(
  db: pog.Connection,
  turn_id: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  tool: String,
  arg_6: String,
  arg_7: Int,
) -> Result(pog.Returned(StartCallRow), pog.QueryError) {
  let decoder = {
    use call_id <- decode.field(0, decode.string)
    decode.success(StartCallRow(call_id:))
  }

  "-- No row when this call was started before, or when the turn has made as many calls
-- of this tool as it may. 0 is no limit. A limit holds under `lock_turn`.
insert into mcp_calls.call (turn_id, call_id, digest, session_id, tool, address)
select $1, $2, $3, nullif($4::text, ''), $5, nullif($6::text, '')
where $7 = 0 or $7 > (
  select count(*) from mcp_calls.call
  where turn_id = $1 and tool = $5
)
on conflict do nothing
returning call_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(tool))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.int(arg_7))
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
update mcp_calls.call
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
/// defined in `./src/mcp_calls/keep_call/sql/unconfirmed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UnconfirmedRow {
  UnconfirmedRow(pending: Int)
}

/// Include child calls: an aggregate report is not a receipt for its rows.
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

  "-- Include child calls: an aggregate report is not a receipt for its rows.
select 1 as pending from mcp_calls.call
where turn_id = $1 and result is null
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
