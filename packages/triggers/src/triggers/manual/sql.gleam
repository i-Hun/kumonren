//// This module contains the code to run the sql queries defined in
//// `./src/triggers/manual/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Bind only the message accepted for this run, in the inbox transaction.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn admit(
  db: pog.Connection,
  trigger_id: String,
  slot: Int,
  arg_3: String,
  message_sequence: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Bind only the message accepted for this run, in the inbox transaction.
update triggers.run
set session_id = $3, message_sequence = $4
where trigger_id = $1 and slot = $2 and state = 'due';
"
  |> pog.query
  |> pog.parameter(pog.text(trigger_id))
  |> pog.parameter(pog.int(slot))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.int(message_sequence))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `enqueue` query
/// defined in `./src/triggers/manual/sql/enqueue.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EnqueueRow {
  EnqueueRow(slot: Int)
}

/// Runs the `enqueue` query
/// defined in `./src/triggers/manual/sql/enqueue.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn enqueue(
  db: pog.Connection,
  arg_1: String,
  arg_2: BitArray,
) -> Result(pog.Returned(EnqueueRow), pog.QueryError) {
  let decoder = {
    use slot <- decode.field(0, decode.int)
    decode.success(EnqueueRow(slot:))
  }

  "with saved as (
  insert into triggers.manual_run (trigger_id, request_digest)
  values ($1, $2)
  returning trigger_id, slot
)
insert into triggers.run (trigger_id, slot, planned_at)
select trigger_id, slot, now() from saved
returning slot;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.bytea(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_request` query
/// defined in `./src/triggers/manual/sql/find_request.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindRequestRow {
  FindRequestRow(slot: Int)
}

/// Runs the `find_request` query
/// defined in `./src/triggers/manual/sql/find_request.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_request(
  db: pog.Connection,
  trigger_id: String,
  arg_2: BitArray,
) -> Result(pog.Returned(FindRequestRow), pog.QueryError) {
  let decoder = {
    use slot <- decode.field(0, decode.int)
    decode.success(FindRequestRow(slot:))
  }

  "select slot from triggers.manual_run where trigger_id = $1 and request_digest = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(trigger_id))
  |> pog.parameter(pog.bytea(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_schedule` query
/// defined in `./src/triggers/manual/sql/lock_schedule.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockScheduleRow {
  LockScheduleRow(paused: Bool, needs_event: Bool, is_loop: Bool)
}

/// Serialize Run now, retries and changes to the schedule's definition.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_schedule(
  db: pog.Connection,
  t_id: String,
  t_person_id: String,
) -> Result(pog.Returned(LockScheduleRow), pog.QueryError) {
  let decoder = {
    use paused <- decode.field(0, decode.bool)
    use needs_event <- decode.field(1, decode.bool)
    use is_loop <- decode.field(2, decode.bool)
    decode.success(LockScheduleRow(paused:, needs_event:, is_loop:))
  }

  "-- Serialize Run now, retries and changes to the schedule's definition.
select t.paused, t.check_kind is not null as needs_event,
  l.trigger_id is not null as is_loop
from triggers.trigger t
left join triggers.conversation_loop l on l.trigger_id = t.id
where t.id = $1 and t.person_id = $2 and t.removed_at is null
for update of t;
"
  |> pog.query
  |> pog.parameter(pog.text(t_id))
  |> pog.parameter(pog.text(t_person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `target` query
/// defined in `./src/triggers/manual/sql/target.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TargetRow {
  TargetRow(session_id: Option(String), message_sequence: Option(Int))
}

/// Runs the `target` query
/// defined in `./src/triggers/manual/sql/target.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn target(
  db: pog.Connection,
  r_trigger_id: String,
  t_person_id: String,
  r_slot: Int,
) -> Result(pog.Returned(TargetRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.optional(decode.string))
    use message_sequence <- decode.field(1, decode.optional(decode.int))
    decode.success(TargetRow(session_id:, message_sequence:))
  }

  "select r.session_id, r.message_sequence
from triggers.run r
join triggers.trigger t on t.id = r.trigger_id
where r.trigger_id = $1 and t.person_id = $2 and r.slot = $3
  and r.slot < 0 and t.removed_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(r_trigger_id))
  |> pog.parameter(pog.text(t_person_id))
  |> pog.parameter(pog.int(r_slot))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
