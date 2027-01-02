//// This module contains the code to run the sql queries defined in
//// `./src/tasks/models/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Runs the `add_backup` query
/// defined in `./src/tasks/models/sql/add_backup.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_backup(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.purpose_backup (board_id, purpose, position, model)
values ($1, $2, $3, $4);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `agent_work` query
/// defined in `./src/tasks/models/sql/agent_work.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AgentWorkRow {
  AgentWorkRow(works: Bool)
}

/// Whether the agent works on a card in this turn without a person, or reviews
/// one. A turn of a chat that goes through its own plan is not such work.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn agent_work(
  db: pog.Connection,
  r_turn_id: String,
) -> Result(pog.Returned(AgentWorkRow), pog.QueryError) {
  let decoder = {
    use works <- decode.field(0, decode.bool)
    decode.success(AgentWorkRow(works:))
  }

  "-- Whether the agent works on a card in this turn without a person, or reviews
-- one. A turn of a chat that goes through its own plan is not such work.
select exists (
  select 1 from tasks.thread_run r
  join tasks.claim c on c.task_id = r.task_id and c.claim_no = r.claim_no
  where r.turn_id = $1 and starts_with(c.worker_id, 'agent/')
) or exists (
  select 1 from tasks.claim where verification_turn = $1 or review_turn = $1
) as works;
"
  |> pog.query
  |> pog.parameter(pog.text(r_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `choose` query
/// defined in `./src/tasks/models/sql/choose.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn choose(
  db: pog.Connection,
  task_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with unschedule as (
  update tasks.plan
  set start_at = null, start_by = null, start_claim = null,
    start_note = 'the card model changed, schedule the start again'
  where task_id = $1 and start_at is not null
    -- A personal card keeps its time: without one it would start at once.
    and not exists (
      select 1 from tasks.task t
      where t.task_id = $1 and t.board_id like 'person/%'
    )
)
update tasks.task set card_model = nullif($2, '') where task_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(task_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `clear_backups` query
/// defined in `./src/tasks/models/sql/clear_backups.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn clear_backups(
  db: pog.Connection,
  board_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from tasks.purpose_backup where board_id = $1 and purpose = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `clear_purpose` query
/// defined in `./src/tasks/models/sql/clear_purpose.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn clear_purpose(
  db: pog.Connection,
  board_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from tasks.purpose_model where board_id = $1 and purpose = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A scheduled member did not agree to pay for the replacement model.
/// An already started attempt, including a pending opening, stays frozen.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn configure(
  db: pog.Connection,
  t_board_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A scheduled member did not agree to pay for the replacement model.
-- An already started attempt, including a pending opening, stays frozen.
with unschedule as (
  update tasks.plan p
  set start_at = null, start_by = null, start_claim = null,
    start_note = 'the board model changed, schedule the start again'
  from tasks.task t
  where t.task_id = p.task_id and p.start_at is not null and t.board_id = $1
    -- A personal card keeps its time: without one it would start at once.
    and t.board_id like 'team/%'
    and t.card_model is null and t.status in ('todo', 'ready')
)
insert into tasks.board_model (board_id, model) values ($1, nullif($2, ''))
on conflict (board_id) do update set model = excluded.model;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `for_turn` query
/// defined in `./src/tasks/models/sql/for_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ForTurnRow {
  ForTurnRow(model: String, purpose: String, source: String)
}

/// A turn may work on several cards. All its bindings must agree, including
/// the one for an expired lease that settlement has not yet recovered.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn for_turn(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ForTurnRow), pog.QueryError) {
  let decoder = {
    use model <- decode.field(0, decode.string)
    use purpose <- decode.field(1, decode.string)
    use source <- decode.field(2, decode.string)
    decode.success(ForTurnRow(model:, purpose:, source:))
  }

  "-- A turn may work on several cards. All its bindings must agree, including
-- the one for an expired lease that settlement has not yet recovered.
select distinct coalesce(case when r.review then coalesce(p.model, c.model) else c.model end, '') as model,
  case when r.review then 'review' else coalesce(p.purpose, 'card') end as purpose,
  case when r.review then coalesce(p.source, 'card')
       when p.model = c.model then p.source
       else coalesce(c.model_source, 'card') end as source
from (
  select task_id, claim_no, starter, false as review from tasks.thread_run where turn_id = $1
  union all
  select task_id, claim_no, null, true as review from tasks.claim
  where verification_turn = $1 or review_turn = $1
) r
join tasks.claim c on c.task_id = r.task_id and c.claim_no = r.claim_no
join tasks.task t on t.task_id = c.task_id
left join tasks.model_pin p on p.board_id = t.board_id and (
  (r.review and p.purpose = 'review' and p.operation =
    case when c.verification_turn = $1 then c.verification_session else c.review_session end)
  -- The board moves the run on recovery and resume. Only the worker
  -- continuing the first assignment inherits its purpose, not a new start.
  or (not r.review and p.purpose in ('subagent', 'specialist') and p.operation = c.task_id
      and (c.claim_no = 1 or c.worker_id = 'agent/' || r.starter || '/1'))
);
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_purpose` query
/// defined in `./src/tasks/models/sql/hold_purpose.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldPurposeRow {
  HoldPurposeRow(model: String)
}

/// Hold the positive choice against replacement or clearing until commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_purpose(
  db: pog.Connection,
  board_id: String,
  purpose: String,
) -> Result(pog.Returned(HoldPurposeRow), pog.QueryError) {
  let decoder = {
    use model <- decode.field(0, decode.string)
    decode.success(HoldPurposeRow(model:))
  }

  "-- Hold the positive choice against replacement or clearing until commit.
select model from tasks.purpose_model
where board_id = $1 and purpose = $2
for share nowait;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(purpose))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `legacy_claim` query
/// defined in `./src/tasks/models/sql/legacy_claim.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LegacyClaimRow {
  LegacyClaimRow(claim_no: Int)
}

/// The caller holds the card lock. A pre-model part receipt has no claim
/// number. Without a turn binding only the first claim cannot be a successor.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn legacy_claim(
  db: pog.Connection,
  c_task_id: String,
  c_laim_no: Int,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(LegacyClaimRow), pog.QueryError) {
  let decoder = {
    use claim_no <- decode.field(0, decode.int)
    decode.success(LegacyClaimRow(claim_no:))
  }

  "-- The caller holds the card lock. A pre-model part receipt has no claim
-- number. Without a turn binding only the first claim cannot be a successor.
select c.claim_no
from tasks.claim c
left join tasks.thread_run r on r.task_id = c.task_id and r.claim_no = c.claim_no
where c.task_id = $1 and c.claim_no = $2 and c.worker_id = 'session/' || $3::text
  and c.model is null and c.outcome is null
  and ((r.session_id = $3 and r.turn_id = $4)
       or (r.turn_id is null and c.claim_no = 1));
"
  |> pog.query
  |> pog.parameter(pog.text(c_task_id))
  |> pog.parameter(pog.int(c_laim_no))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_inheriting` query
/// defined in `./src/tasks/models/sql/lock_inheriting.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockInheritingRow {
  LockInheritingRow(locked: Int)
}

/// Order a setting change against a concurrent claim or schedule. Take the
/// locks before looking at plans: a scheduler may still be inserting one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_inheriting(
  db: pog.Connection,
  board_id: String,
) -> Result(pog.Returned(LockInheritingRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.int)
    decode.success(LockInheritingRow(locked:))
  }

  "-- Order a setting change against a concurrent claim or schedule. Take the
-- locks before looking at plans: a scheduler may still be inserting one.
select count(*) as locked from (
  select task_id from tasks.task
  where board_id = $1 and card_model is null and status not in ('done', 'cancelled')
  order by task_id for update
) as cards;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pin_model` query
/// defined in `./src/tasks/models/sql/pin_model.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PinModelRow {
  PinModelRow(model: String, source: String)
}

/// Runs the `pin_model` query
/// defined in `./src/tasks/models/sql/pin_model.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pin_model(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(PinModelRow), pog.QueryError) {
  let decoder = {
    use model <- decode.field(0, decode.string)
    use source <- decode.field(1, decode.string)
    decode.success(PinModelRow(model:, source:))
  }

  "insert into tasks.model_pin (board_id, purpose, operation, model, source)
values ($1, $2, $3, $4, $5)
on conflict (board_id, purpose, operation) do nothing
returning model, source;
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

/// A row you get from running the `read_backups` query
/// defined in `./src/tasks/models/sql/read_backups.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadBackupsRow {
  ReadBackupsRow(purpose: String, model: String)
}

/// Runs the `read_backups` query
/// defined in `./src/tasks/models/sql/read_backups.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_backups(
  db: pog.Connection,
  board_id: String,
) -> Result(pog.Returned(ReadBackupsRow), pog.QueryError) {
  let decoder = {
    use purpose <- decode.field(0, decode.string)
    use model <- decode.field(1, decode.string)
    decode.success(ReadBackupsRow(purpose:, model:))
  }

  "select purpose, model from tasks.purpose_backup
where board_id = $1
order by purpose, position;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_pin` query
/// defined in `./src/tasks/models/sql/read_pin.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadPinRow {
  ReadPinRow(model: String, source: String)
}

/// Runs the `read_pin` query
/// defined in `./src/tasks/models/sql/read_pin.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_pin(
  db: pog.Connection,
  board_id: String,
  purpose: String,
  arg_3: String,
) -> Result(pog.Returned(ReadPinRow), pog.QueryError) {
  let decoder = {
    use model <- decode.field(0, decode.string)
    use source <- decode.field(1, decode.string)
    decode.success(ReadPinRow(model:, source:))
  }

  "select model, source from tasks.model_pin
where board_id = $1 and purpose = $2 and operation = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(purpose))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_purposes` query
/// defined in `./src/tasks/models/sql/read_purposes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadPurposesRow {
  ReadPurposesRow(purpose: String, model: String)
}

/// Runs the `read_purposes` query
/// defined in `./src/tasks/models/sql/read_purposes.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_purposes(
  db: pog.Connection,
  board_id: String,
) -> Result(pog.Returned(ReadPurposesRow), pog.QueryError) {
  let decoder = {
    use purpose <- decode.field(0, decode.string)
    use model <- decode.field(1, decode.string)
    decode.success(ReadPurposesRow(purpose:, model:))
  }

  "select purpose, model from tasks.purpose_model where board_id = $1 order by purpose;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_request` query
/// defined in `./src/tasks/models/sql/read_request.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadRequestRow {
  ReadRequestRow(digest: String)
}

/// Runs the `read_request` query
/// defined in `./src/tasks/models/sql/read_request.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_request(
  db: pog.Connection,
  board_id: String,
  operation: String,
  arg_3: String,
) -> Result(pog.Returned(ReadRequestRow), pog.QueryError) {
  let decoder = {
    use digest <- decode.field(0, decode.string)
    decode.success(ReadRequestRow(digest:))
  }

  "select digest from tasks.board_request
where board_id = $1 and operation = $2 and request_key = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(board_id))
  |> pog.parameter(pog.text(operation))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_setting` query
/// defined in `./src/tasks/models/sql/read_setting.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadSettingRow {
  ReadSettingRow(model: Option(String))
}

/// Runs the `read_setting` query
/// defined in `./src/tasks/models/sql/read_setting.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_setting(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadSettingRow), pog.QueryError) {
  let decoder = {
    use model <- decode.field(0, decode.optional(decode.string))
    decode.success(ReadSettingRow(model:))
  }

  "select model from tasks.board_model where board_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `save_request` query
/// defined in `./src/tasks/models/sql/save_request.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_request(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.board_request (board_id, operation, request_key, digest)
values ($1, $2, $3, $4);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `set_purpose` query
/// defined in `./src/tasks/models/sql/set_purpose.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_purpose(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into tasks.purpose_model (board_id, purpose, model) values ($1, $2, $3)
on conflict (board_id, purpose) do update set model = excluded.model;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
