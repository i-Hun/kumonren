//// This module contains the code to run the sql queries defined in
//// `./src/tasks/goal/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Removes a schedule, with a note when it was refused.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn clear_start(
  db: pog.Connection,
  task_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Removes a schedule, with a note when it was refused.
update tasks.plan
set start_at = null, start_by = null, start_note = nullif($2, '')
where task_id = $1 and start_at is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A start that did not finish: it keeps its schedule.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn defer_start(
  db: pog.Connection,
  task_id: String,
  arg_2: String,
  start_tried: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A start that did not finish: it keeps its schedule.
update tasks.plan
set start_note = $2, start_tried = $3
where task_id = $1 and start_at is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(start_tried))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The turn brought no result of its check command.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_command(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The turn brought no result of its check command.
delete from tasks.command_result
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The verdict of a cycle. The first one stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn judge_cycle(
  db: pog.Connection,
  task_id: String,
  claim_no: Int,
  cycle_no: Int,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
  arg_8: Bool,
  arg_9: Int,
  arg_10: String,
  judge_cost_micro: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The verdict of a cycle. The first one stays.
update tasks.cycle
set turn_id = $4, verdict = $5, gaps = $6, evidence_digest = $7,
  exit_code = case when $8 then $9::int end,
  output = case when $8 then $10::text end,
  judge_cost_micro = $11
where task_id = $1 and claim_no = $2 and cycle_no = $3 and verdict is null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(claim_no))
  |> pog.parameter(pog.int(cycle_no))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.bool(arg_8))
  |> pog.parameter(pog.int(arg_9))
  |> pog.parameter(pog.text(arg_10))
  |> pog.parameter(pog.int(judge_cost_micro))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_cycles` query
/// defined in `./src/tasks/goal/sql/list_cycles.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListCyclesRow {
  ListCyclesRow(
    claim_no: Int,
    cycle_no: Int,
    session_id: String,
    message_sequence: Int,
    turn_id: String,
    verdict: String,
    gaps: String,
    evidence_digest: String,
    checked: Bool,
    exit_code: Int,
    output: String,
    judge_cost_micro: Int,
  )
}

/// The cycles of a card, oldest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_cycles(
  db: pog.Connection,
  task_id: String,
) -> Result(pog.Returned(ListCyclesRow), pog.QueryError) {
  let decoder = {
    use claim_no <- decode.field(0, decode.int)
    use cycle_no <- decode.field(1, decode.int)
    use session_id <- decode.field(2, decode.string)
    use message_sequence <- decode.field(3, decode.int)
    use turn_id <- decode.field(4, decode.string)
    use verdict <- decode.field(5, decode.string)
    use gaps <- decode.field(6, decode.string)
    use evidence_digest <- decode.field(7, decode.string)
    use checked <- decode.field(8, decode.bool)
    use exit_code <- decode.field(9, decode.int)
    use output <- decode.field(10, decode.string)
    use judge_cost_micro <- decode.field(11, decode.int)
    decode.success(ListCyclesRow(
      claim_no:,
      cycle_no:,
      session_id:,
      message_sequence:,
      turn_id:,
      verdict:,
      gaps:,
      evidence_digest:,
      checked:,
      exit_code:,
      output:,
      judge_cost_micro:,
    ))
  }

  "-- The cycles of a card, oldest first.
select claim_no, cycle_no, session_id,
  coalesce(message_sequence, 0) as message_sequence,
  coalesce(turn_id, '') as turn_id,
  coalesce(verdict, '') as verdict,
  coalesce(gaps, '') as gaps,
  coalesce(evidence_digest, '') as evidence_digest,
  exit_code is not null as checked,
  coalesce(exit_code, 0) as exit_code,
  coalesce(output, '') as output,
  judge_cost_micro
from tasks.cycle
where task_id = $1
order by claim_no, cycle_no;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_due` query
/// defined in `./src/tasks/goal/sql/list_due.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListDueRow {
  ListDueRow(
    board_id: String,
    task_id: String,
    start_at: Option(Int),
    start_by: Option(String),
    start_claim: Option(Int),
  )
}

/// The cards whose start is due, on every board, the most urgent first: ready ones, and those that a hub
/// claimed for the schedule and did not finish to start. Those that did not start
/// at the last try come last within their priority, the one tried longest ago first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_due(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(ListDueRow), pog.QueryError) {
  let decoder = {
    use board_id <- decode.field(0, decode.string)
    use task_id <- decode.field(1, decode.string)
    use start_at <- decode.field(2, decode.optional(decode.int))
    use start_by <- decode.field(3, decode.optional(decode.string))
    use start_claim <- decode.field(4, decode.optional(decode.int))
    decode.success(ListDueRow(
      board_id:,
      task_id:,
      start_at:,
      start_by:,
      start_claim:,
    ))
  }

  "-- The cards whose start is due, on every board, the most urgent first: ready ones, and those that a hub
-- claimed for the schedule and did not finish to start. Those that did not start
-- at the last try come last within their priority, the one tried longest ago first.
select t.board_id, t.task_id, p.start_at, p.start_by, p.start_claim
from tasks.plan p
join tasks.task t on t.task_id = p.task_id
-- A personal card is dispatched with the other cards of its board.
where t.board_id like 'team/%' and p.start_at <= $1 and (
  (t.status = 'ready' and t.claim_no = p.start_claim)
  or (t.status = 'running' and t.claim_no = p.start_claim + 1)
)
order by t.priority desc, coalesce(p.start_tried, 0), p.start_at, t.task_id
limit 100;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_plan_card` query
/// defined in `./src/tasks/goal/sql/lock_plan_card.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockPlanCardRow {
  LockPlanCardRow(board_id: String)
}

/// The caller validated evidence and scheduling against this card. Recheck
/// those values while taking the same lock as an edit or assignment.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_plan_card(
  db: pog.Connection,
  task_id: String,
) -> Result(pog.Returned(LockPlanCardRow), pog.QueryError) {
  let decoder = {
    use board_id <- decode.field(0, decode.string)
    decode.success(LockPlanCardRow(board_id:))
  }

  "-- The caller validated evidence and scheduling against this card. Recheck
-- those values while taking the same lock as an edit or assignment.
select board_id from tasks.task where task_id = $1 for update;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The message of a cycle was sent again: the row follows it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn move_message(
  db: pog.Connection,
  task_id: String,
  claim_no: Int,
  cycle_no: Int,
  message_sequence: Int,
  message_sequence_1: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The message of a cycle was sent again: the row follows it.
update tasks.cycle
set message_sequence = $5
where task_id = $1 and claim_no = $2 and cycle_no = $3
  and message_sequence = $4 and verdict is null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(claim_no))
  |> pog.parameter(pog.int(cycle_no))
  |> pog.parameter(pog.int(message_sequence))
  |> pog.parameter(pog.int(message_sequence_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A repeat changes nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn open_cycle(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: Int,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A repeat changes nothing.
insert into tasks.cycle (task_id, claim_no, cycle_no, session_id)
values ($1, $2, $3, $4)
on conflict (task_id, claim_no, cycle_no) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_command` query
/// defined in `./src/tasks/goal/sql/read_command.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadCommandRow {
  ReadCommandRow(exit_code: Int, output: String)
}

/// What the check command of a turn gave.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_command(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadCommandRow), pog.QueryError) {
  let decoder = {
    use exit_code <- decode.field(0, decode.int)
    use output <- decode.field(1, decode.string)
    decode.success(ReadCommandRow(exit_code:, output:))
  }

  "-- What the check command of a turn gave.
select exit_code, output
from tasks.command_result
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_plan` query
/// defined in `./src/tasks/goal/sql/read_plan.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadPlanRow {
  ReadPlanRow(
    mode: String,
    criterion: String,
    check_command: String,
    max_cycles: Int,
    budget_micro: Int,
    deadline: Int,
    start_at: Int,
    start_by: String,
    start_note: String,
  )
}

/// The run plan of a card.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_plan(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadPlanRow), pog.QueryError) {
  let decoder = {
    use mode <- decode.field(0, decode.string)
    use criterion <- decode.field(1, decode.string)
    use check_command <- decode.field(2, decode.string)
    use max_cycles <- decode.field(3, decode.int)
    use budget_micro <- decode.field(4, decode.int)
    use deadline <- decode.field(5, decode.int)
    use start_at <- decode.field(6, decode.int)
    use start_by <- decode.field(7, decode.string)
    use start_note <- decode.field(8, decode.string)
    decode.success(ReadPlanRow(
      mode:,
      criterion:,
      check_command:,
      max_cycles:,
      budget_micro:,
      deadline:,
      start_at:,
      start_by:,
      start_note:,
    ))
  }

  "-- The run plan of a card.
select mode, coalesce(criterion, '') as criterion,
  coalesce(check_command, '') as check_command, max_cycles,
  coalesce(budget_micro, 0) as budget_micro,
  coalesce(deadline, 0) as deadline,
  coalesce(start_at, 0) as start_at,
  coalesce(start_by, '') as start_by,
  coalesce(start_note, '') as start_note
from tasks.plan
where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The last report of a turn that its engine still holds wins.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_command(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The last report of a turn that its engine still holds wins.
insert into tasks.command_result (turn_id, exit_code, output)
values ($1, $2, $3)
on conflict (turn_id) do update set
  exit_code = excluded.exit_code,
  output = excluded.output;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `session_cycle` query
/// defined in `./src/tasks/goal/sql/session_cycle.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SessionCycleRow {
  SessionCycleRow(
    task_id: String,
    claim_no: Int,
    cycle_no: Int,
    message_sequence: Int,
  )
}

/// The latest cycle that a conversation holds.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn session_cycle(
  db: pog.Connection,
  session_id: String,
) -> Result(pog.Returned(SessionCycleRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use claim_no <- decode.field(1, decode.int)
    use cycle_no <- decode.field(2, decode.int)
    use message_sequence <- decode.field(3, decode.int)
    decode.success(SessionCycleRow(
      task_id:,
      claim_no:,
      cycle_no:,
      message_sequence:,
    ))
  }

  "-- The latest cycle that a conversation holds.
select task_id, claim_no, cycle_no, coalesce(message_sequence, 0)
  as message_sequence
from tasks.cycle
where session_id = $1
order by claim_no desc, cycle_no desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `set_goal` query
/// defined in `./src/tasks/goal/sql/set_goal.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SetGoalRow {
  SetGoalRow(task_id: String)
}

/// Writes how a card runs, only before it starts. Another plan removes the
/// schedule: a member agreed to pay for the plan that they saw.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_goal(
  db: pog.Connection,
  task_id: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: Int,
  arg_6: Int,
  arg_7: Int,
) -> Result(pog.Returned(SetGoalRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    decode.success(SetGoalRow(task_id:))
  }

  "-- Writes how a card runs, only before it starts. Another plan removes the
-- schedule: a member agreed to pay for the plan that they saw.
insert into tasks.plan as p (
  task_id, mode, criterion, check_command, max_cycles, budget_micro, deadline
)
select task_id, $2, nullif($3, ''), nullif($4, ''), $5,
  nullif($6, 0)::bigint, nullif($7, 0)::bigint
from tasks.task
where task_id = $1 and status in ('todo', 'ready')
for update
on conflict (task_id) do update set
  mode = excluded.mode,
  criterion = excluded.criterion,
  check_command = excluded.check_command,
  max_cycles = excluded.max_cycles,
  budget_micro = excluded.budget_micro,
  deadline = excluded.deadline,
  -- A personal card keeps its time: without one it would start at once.
  start_note = case
    when p.start_at is null or exists (
      select 1 from tasks.task t
      where t.task_id = p.task_id and t.board_id like 'person/%'
    ) then p.start_note
    else 'the plan changed, schedule the start again'
  end,
  start_at = case when exists (
    select 1 from tasks.task t
    where t.task_id = p.task_id and t.board_id like 'person/%'
  ) then p.start_at end,
  start_by = case when exists (
    select 1 from tasks.task t
    where t.task_id = p.task_id and t.board_id like 'person/%'
  ) then p.start_by end,
  start_claim = case when exists (
    select 1 from tasks.task t
    where t.task_id = p.task_id and t.board_id like 'person/%'
  ) then p.start_claim end
returning p.task_id;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.parameter(pog.int(arg_6))
  |> pog.parameter(pog.int(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The message of a cycle. The first one stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_message(
  db: pog.Connection,
  task_id: String,
  claim_no: Int,
  cycle_no: Int,
  message_sequence: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The message of a cycle. The first one stays.
update tasks.cycle
set message_sequence = $4
where task_id = $1 and claim_no = $2 and cycle_no = $3
  and message_sequence is null;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(claim_no))
  |> pog.parameter(pog.int(cycle_no))
  |> pog.parameter(pog.int(message_sequence))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `set_start` query
/// defined in `./src/tasks/goal/sql/set_start.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SetStartRow {
  SetStartRow(task_id: String)
}

/// Schedules the start of a card that has not started.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_start(
  db: pog.Connection,
  task_id: String,
  arg_2: Int,
  arg_3: String,
) -> Result(pog.Returned(SetStartRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    decode.success(SetStartRow(task_id:))
  }

  "-- Schedules the start of a card that has not started.
insert into tasks.plan as p (task_id, mode, start_at, start_by, start_claim)
select task_id, 'classic', $2, $3, claim_no
from tasks.task
where task_id = $1 and status in ('todo', 'ready')
for update
on conflict (task_id) do update set
  start_at = excluded.start_at,
  start_by = excluded.start_by,
  start_claim = excluded.start_claim,
  start_note = null,
  start_tried = null
returning p.task_id;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
