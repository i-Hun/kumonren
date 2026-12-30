//// This module contains the code to run the sql queries defined in
//// `./src/triggers/loop_budget/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `block_spend` query
/// defined in `./src/triggers/loop_budget/sql/block_spend.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn block_spend(
  db: pog.Connection,
  trigger_id: String,
  arg_2: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update triggers.run
set loop_spend_blocked = true
where trigger_id = $1 and slot = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(trigger_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_runs` query
/// defined in `./src/triggers/loop_budget/sql/lock_runs.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockRunsRow {
  LockRunsRow(trigger_id: String, slot: Int)
}

/// Use the scheduler's trigger lock, in the same order for shared work.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_runs(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(Int),
) -> Result(pog.Returned(LockRunsRow), pog.QueryError) {
  let decoder = {
    use trigger_id <- decode.field(0, decode.string)
    use slot <- decode.field(1, decode.int)
    decode.success(LockRunsRow(trigger_id:, slot:))
  }

  "-- Use the scheduler's trigger lock, in the same order for shared work.
select r.trigger_id, r.slot
from unnest($1::text[], $2::bigint[]) as opening(session_id, sequence)
join triggers.run r using (session_id)
join triggers.conversation_loop l on l.trigger_id = r.trigger_id
join triggers.trigger t on t.id = r.trigger_id
where r.message_sequence = opening.sequence and l.session_id = opening.session_id
order by t.id, r.slot
for update of t;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_budget` query
/// defined in `./src/triggers/loop_budget/sql/read_budget.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadBudgetRow {
  ReadBudgetRow(spend_micro: Int, loop_spend_blocked: Bool, active: Bool)
}

/// Read the current flags after acquiring the trigger lock, not in its snapshot.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_budget(
  db: pog.Connection,
  r_trigger_id: String,
  arg_2: Int,
) -> Result(pog.Returned(ReadBudgetRow), pog.QueryError) {
  let decoder = {
    use spend_micro <- decode.field(0, decode.int)
    use loop_spend_blocked <- decode.field(1, decode.bool)
    use active <- decode.field(2, decode.bool)
    decode.success(ReadBudgetRow(spend_micro:, loop_spend_blocked:, active:))
  }

  "-- Read the current flags after acquiring the trigger lock, not in its snapshot.
select l.spend_micro, r.loop_spend_blocked,
  (coalesce(l.active_slot = r.slot, false) and l.terminal_reason is null
    and t.removed_at is null and not t.paused) as active
from triggers.run r
join triggers.conversation_loop l on l.trigger_id = r.trigger_id
join triggers.trigger t on t.id = r.trigger_id
where r.trigger_id = $1 and r.slot = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(r_trigger_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
