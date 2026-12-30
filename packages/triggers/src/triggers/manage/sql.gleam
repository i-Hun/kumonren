//// This module contains the code to run the sql queries defined in
//// `./src/triggers/manage/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_triggers` query
/// defined in `./src/triggers/manage/sql/list_triggers.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListTriggersRow {
  ListTriggersRow(
    id: String,
    team: String,
    name: String,
    prompt: String,
    conversation: String,
    cron: String,
    zone: String,
    next_at: Int,
    paused: Bool,
    check_kind: String,
    check_header: String,
    script: String,
    only_field: String,
    only_values: List(String),
    report: String,
    loop_status: String,
  )
}

/// The triggers of a person, the newest first. An empty text stands for none, and
/// a time of 0 for nothing left to start.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_triggers(
  db: pog.Connection,
  t_person_id: String,
  arg_2: String,
) -> Result(pog.Returned(ListTriggersRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use team <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use prompt <- decode.field(3, decode.string)
    use conversation <- decode.field(4, decode.string)
    use cron <- decode.field(5, decode.string)
    use zone <- decode.field(6, decode.string)
    use next_at <- decode.field(7, decode.int)
    use paused <- decode.field(8, decode.bool)
    use check_kind <- decode.field(9, decode.string)
    use check_header <- decode.field(10, decode.string)
    use script <- decode.field(11, decode.string)
    use only_field <- decode.field(12, decode.string)
    use only_values <- decode.field(13, decode.list(decode.string))
    use report <- decode.field(14, decode.string)
    use loop_status <- decode.field(15, decode.string)
    decode.success(ListTriggersRow(
      id:,
      team:,
      name:,
      prompt:,
      conversation:,
      cron:,
      zone:,
      next_at:,
      paused:,
      check_kind:,
      check_header:,
      script:,
      only_field:,
      only_values:,
      report:,
      loop_status:,
    ))
  }

  "-- The triggers of a person, the newest first. An empty text stands for none, and
-- a time of 0 for nothing left to start.
select
  id,
  coalesce(team, '') as team,
  name,
  prompt,
  coalesce(conversation, '') as conversation,
  coalesce(cron, '') as cron,
  coalesce(zone, '') as zone,
  coalesce(extract(epoch from next_at)::bigint, 0) as next_at,
  paused,
  coalesce(check_kind, '') as check_kind,
  coalesce(check_header, '') as check_header,
  coalesce(script, '') as script,
  coalesce(only_field, '') as only_field,
  coalesce(only_values, '{}') as only_values,
  t.report,
  coalesce(case when l.trigger_id is not null then coalesce(l.terminal_reason, 'active') end, '') as loop_status
from triggers.trigger t
left join triggers.conversation_loop l on l.trigger_id = t.id
where t.person_id = $1 and t.removed_at is null
  and ($2 = '' or t.team = $2)
order by created_at desc, id;
"
  |> pog.query
  |> pog.parameter(pog.text(t_person_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_for_resume` query
/// defined in `./src/triggers/manage/sql/lock_for_resume.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockForResumeRow {
  LockForResumeRow(
    paused: Bool,
    waits_for_events: Bool,
    cron: String,
    zone: String,
    next_at: Int,
  )
}

/// Take the trigger lock used by tick resolution before reading its deadline.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_for_resume(
  db: pog.Connection,
  id: String,
  person_id: String,
) -> Result(pog.Returned(LockForResumeRow), pog.QueryError) {
  let decoder = {
    use paused <- decode.field(0, decode.bool)
    use waits_for_events <- decode.field(1, decode.bool)
    use cron <- decode.field(2, decode.string)
    use zone <- decode.field(3, decode.string)
    use next_at <- decode.field(4, decode.int)
    decode.success(LockForResumeRow(
      paused:,
      waits_for_events:,
      cron:,
      zone:,
      next_at:,
    ))
  }

  "-- Take the trigger lock used by tick resolution before reading its deadline.
select paused, check_kind is not null as waits_for_events,
  coalesce(cron, '') as cron, coalesce(zone, '') as zone,
  coalesce(extract(epoch from next_at)::bigint, 0) as next_at
from triggers.trigger
where id = $1 and person_id = $2 and removed_at is null
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pause_conversations` query
/// defined in `./src/triggers/manage/sql/pause_conversations.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PauseConversationsRow {
  PauseConversationsRow(id: String)
}

/// A name alone is not an address: it is local to both the owner and team.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pause_conversations(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
  arg_3: List(String),
) -> Result(pog.Returned(PauseConversationsRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(PauseConversationsRow(id:))
  }

  "-- A name alone is not an address: it is local to both the owner and team.
update triggers.trigger t set paused = true,
  next_at = case
    when exists (select 1 from triggers.conversation_loop l where l.trigger_id = t.id)
    then null else t.next_at
  end
from unnest($1::text[], $2::text[], $3::text[]) as chosen(person, scope, name)
where t.person_id = chosen.person and t.conversation = chosen.name
  and coalesce('team/' || t.team, '') = chosen.scope and t.removed_at is null
returning t.id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `pause_every` query
/// defined in `./src/triggers/manage/sql/pause_every.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pause_every(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update triggers.trigger
set paused = true
where not paused and removed_at is null
  and (next_at is not null or check_kind is not null or exists (
    select 1 from triggers.conversation_loop l
    where l.trigger_id = triggers.trigger.id and l.terminal_reason is null
  ));
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `pause_trigger` query
/// defined in `./src/triggers/manage/sql/pause_trigger.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pause_trigger(
  db: pog.Connection,
  id: String,
  person_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update triggers.trigger
set paused = true
where id = $1 and person_id = $2 and removed_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A fresh snapshot after pausing also sees runs fired while acquiring the locks.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn refuse_quarantined(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A fresh snapshot after pausing also sees runs fired while acquiring the locks.
with stopped as (
  update triggers.conversation_loop
  set terminal_reason = 'agent_quarantined'
  where trigger_id = any($1::text[]) and terminal_reason is null
)
update triggers.run set state = 'refused', note = 'agent_quarantined', ended_at = now()
where state = 'due' and trigger_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs that were not sent yet do not start once their trigger is stopped.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn refuse_waiting(
  db: pog.Connection,
  arg_1: String,
  slot: Int,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Runs that were not sent yet do not start once their trigger is stopped.
update triggers.run
set state = 'refused', ended_at = now(),
  note = case when slot = $2 then $3::text else 'stopped' end
where state = 'due' and ($1 = '' or trigger_id = $1)
  -- A paused loop keeps an unsent slot. A removal still refuses it.
  and not exists (
    select 1 from triggers.conversation_loop l join triggers.trigger t on t.id = l.trigger_id
    where l.trigger_id = triggers.run.trigger_id and t.removed_at is null
  );
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(slot))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `remove_trigger` query
/// defined in `./src/triggers/manage/sql/remove_trigger.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RemoveTriggerRow {
  RemoveTriggerRow(changed: Bool)
}

/// A repeat changes nothing and still finds it, even across concurrent removals.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove_trigger(
  db: pog.Connection,
  id: String,
  person_id: String,
) -> Result(pog.Returned(RemoveTriggerRow), pog.QueryError) {
  let decoder = {
    use changed <- decode.field(0, decode.bool)
    decode.success(RemoveTriggerRow(changed:))
  }

  "-- A repeat changes nothing and still finds it, even across concurrent removals.
with found as (
  select id, removed_at is null as live
  from triggers.trigger
  where id = $1 and person_id = $2
  for update
), removed as (
  update triggers.trigger t
  set removed_at = now(), next_at = null
  from found
  where t.id = found.id and found.live
  returning t.id
), cancelled as (
  update triggers.conversation_loop l
  set terminal_reason = coalesce(l.terminal_reason, 'cancelled')
  from removed r where l.trigger_id = r.id
)
select exists(select 1 from removed) as changed
from found;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Goes on from the next time after now: what passed while paused does not start.
/// A time of 0 is for one that waits for events.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn resume_trigger(
  db: pog.Connection,
  id: String,
  person_id: String,
  arg_3: Int,
  arg_4: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Goes on from the next time after now: what passed while paused does not start.
-- A time of 0 is for one that waits for events.
update triggers.trigger
set paused = false, next_at = to_timestamp(nullif($3::bigint, 0)),
  next_wall = nullif($4::bigint, 0)
where id = $1 and person_id = $2 and removed_at is null
  and (next_at is not null or check_kind is not null or exists (
    select 1 from triggers.conversation_loop l
    where l.trigger_id = triggers.trigger.id and l.terminal_reason is null
  ));
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
