//// This module contains the code to run the sql queries defined in
//// `./src/usage/settle/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The debit of one request. Its primary key makes a second debit impossible.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn charge_reservation(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: Int,
  arg_5: Int,
  arg_6: Int,
  arg_7: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The debit of one request. Its primary key makes a second debit impossible.
insert into usage.charge (
  request_id,
  model_actual,
  input_tokens,
  output_tokens,
  cost_micro,
  cached_input_tokens,
  cache_write_tokens
)
values ($1, $2, $3, $4, $5, $6, $7);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.parameter(pog.int(arg_6))
  |> pog.parameter(pog.int(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_charge` query
/// defined in `./src/usage/settle/sql/find_charge.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindChargeRow {
  FindChargeRow(
    model_actual: String,
    input_tokens: Int,
    output_tokens: Int,
    cost_micro: Int,
    cached_input_tokens: Int,
    cache_write_tokens: Int,
  )
}

/// The charge of an earlier settlement, read in its own statement.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_charge(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindChargeRow), pog.QueryError) {
  let decoder = {
    use model_actual <- decode.field(0, decode.string)
    use input_tokens <- decode.field(1, decode.int)
    use output_tokens <- decode.field(2, decode.int)
    use cost_micro <- decode.field(3, decode.int)
    use cached_input_tokens <- decode.field(4, decode.int)
    use cache_write_tokens <- decode.field(5, decode.int)
    decode.success(FindChargeRow(
      model_actual:,
      input_tokens:,
      output_tokens:,
      cost_micro:,
      cached_input_tokens:,
      cache_write_tokens:,
    ))
  }

  "-- The charge of an earlier settlement, read in its own statement.
select
  model_actual,
  input_tokens,
  output_tokens,
  cost_micro,
  cached_input_tokens,
  cache_write_tokens
from usage.charge
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `flush` query
/// defined in `./src/usage/settle/sql/flush.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FlushRow {
  FlushRow(position: String)
}

/// Waits until the disk has everything that was committed before. The empty
/// message is the last record of the log, and with the last argument PostgreSQL
/// writes the log up to it. It locks no row, and it waits for the disk of this
/// server only, not for a synchronous standby.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn flush(
  db: pog.Connection,
) -> Result(pog.Returned(FlushRow), pog.QueryError) {
  let decoder = {
    use position <- decode.field(0, decode.string)
    decode.success(FlushRow(position:))
  }

  "-- Waits until the disk has everything that was committed before. The empty
-- message is the last record of the log, and with the last argument PostgreSQL
-- writes the log up to it. It locks no row, and it waits for the disk of this
-- server only, not for a synchronous standby.
select pg_logical_emit_message(false, 'usage', '', true)::text as position;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_reservation` query
/// defined in `./src/usage/settle/sql/lock_reservation.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockReservationRow {
  LockReservationRow(
    turn_id: String,
    account: String,
    period: String,
    maximum_micro: Int,
    state: String,
  )
}

/// The row lock orders every change of one reservation. The state is read in
/// this statement, not together with a lock on a budget, so it is current.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_reservation(
  db: pog.Connection,
  request_id: String,
) -> Result(pog.Returned(LockReservationRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use account <- decode.field(1, decode.string)
    use period <- decode.field(2, decode.string)
    use maximum_micro <- decode.field(3, decode.int)
    use state <- decode.field(4, decode.string)
    decode.success(LockReservationRow(
      turn_id:,
      account:,
      period:,
      maximum_micro:,
      state:,
    ))
  }

  "-- The row lock orders every change of one reservation. The state is read in
-- this statement, not together with a lock on a budget, so it is current.
select turn_id, account, period, maximum_micro, state
from usage.reservation
where request_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `move_budget` query
/// defined in `./src/usage/settle/sql/move_budget.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MoveBudgetRow {
  MoveBudgetRow(commit_mode: String)
}

/// Returns the hold and adds the real cost. The cost may be above the maximum;
/// it is recorded as it is, the debit is never cut.
/// Only the local meter can defer the disk wait.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn move_budget(
  db: pog.Connection,
  account: String,
  period: String,
  arg_3: Int,
  arg_4: Int,
  arg_5: Bool,
) -> Result(pog.Returned(MoveBudgetRow), pog.QueryError) {
  let decoder = {
    use commit_mode <- decode.field(0, decode.string)
    decode.success(MoveBudgetRow(commit_mode:))
  }

  "-- Returns the hold and adds the real cost. The cost may be above the maximum;
-- it is recorded as it is, the debit is never cut.
-- Only the local meter can defer the disk wait.
update usage.budget
set reserved_micro = reserved_micro - $3,
    settled_micro = settled_micro + $4
where account = $1 and period = $2
returning set_config(
  'synchronous_commit',
  case when current_setting('synchronous_standby_names') <> '' then
         case when current_setting('synchronous_commit') = 'remote_apply' then 'remote_apply'
              else 'on' end
       when $5 then 'off' else current_setting('synchronous_commit') end,
  true
) as commit_mode;
"
  |> pog.query
  |> pog.parameter(pog.text(account))
  |> pog.parameter(pog.text(period))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.bool(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `settle_reservation` query
/// defined in `./src/usage/settle/sql/settle_reservation.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn settle_reservation(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update usage.reservation
set state = 'settled'
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
