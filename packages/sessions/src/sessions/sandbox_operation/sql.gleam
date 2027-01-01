//// This module contains the code to run the sql queries defined in
//// `./src/sessions/sandbox_operation/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `admit` query
/// defined in `./src/sessions/sandbox_operation/sql/admit.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AdmitRow {
  AdmitRow(operation_id: String)
}

/// A fresh statement after both locks: the lease may have expired while waiting.
/// A new claim can inspect or interrupt older work, but cannot add to it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn admit(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  t_urn_id: String,
  t_session_id: String,
  t_claim_number: Int,
  t_sandbox_name: String,
) -> Result(pog.Returned(AdmitRow), pog.QueryError) {
  let decoder = {
    use operation_id <- decode.field(0, decode.string)
    decode.success(AdmitRow(operation_id:))
  }

  "-- A fresh statement after both locks: the lease may have expired while waiting.
-- A new claim can inspect or interrupt older work, but cannot add to it.
insert into sessions.sandbox_operation
  (operation_id, sandbox_name, turn_id, claim_number, action)
select $1, t.sandbox_name, t.turn_id, t.claim_number, $2::text
from sessions.turn t
where t.turn_id = $3 and t.session_id = $4 and t.claim_number = $5
  and t.sandbox_name = $6 and t.sandbox_name <> ''
  and t.state = 'running' and t.lease_expires_at > clock_timestamp()
  and (
    $2 = 'state'
    or ($2 = 'stop' and t.stop_requested_at is not null)
    or ($2 in ('command', 'start') and t.stop_requested_at is null)
  )
  and not exists (
    select 1 from sessions.sandbox_operation pending
    where pending.sandbox_name = t.sandbox_name and pending.finished_at is null
      and (pending.turn_id <> t.turn_id
        or (pending.claim_number <> t.claim_number and $2 in ('command', 'start')))
  )
on conflict (operation_id) do nothing
returning operation_id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(t_urn_id))
  |> pog.parameter(pog.text(t_session_id))
  |> pog.parameter(pog.int(t_claim_number))
  |> pog.parameter(pog.text(t_sandbox_name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `close_stuck` query
/// defined in `./src/sessions/sandbox_operation/sql/close_stuck.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CloseStuckRow {
  CloseStuckRow(operation_id: String)
}

/// The sandbox was seen stopped after the take $1, so nothing that was open at
/// the take runs any more. What is younger belongs to somebody else. $2 is the
/// same as for the take.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_stuck(
  db: pog.Connection,
  own_operation_id: String,
  arg_2: Int,
) -> Result(pog.Returned(CloseStuckRow), pog.QueryError) {
  let decoder = {
    use operation_id <- decode.field(0, decode.string)
    decode.success(CloseStuckRow(operation_id:))
  }

  "-- The sandbox was seen stopped after the take $1, so nothing that was open at
-- the take runs any more. What is younger belongs to somebody else. $2 is the
-- same as for the take.
update sessions.sandbox_operation o
set finished_at = clock_timestamp()
from sessions.sandbox_operation own
where own.operation_id = $1 and own.finished_at is null
  and o.sandbox_name = own.sandbox_name and o.finished_at is null
  and (o.operation_id = own.operation_id
    or o.admitted_at < own.admitted_at - make_interval(secs => $2::int))
returning o.operation_id;
"
  |> pog.query
  |> pog.parameter(pog.text(own_operation_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `due_script_mailboxes` query
/// defined in `./src/sessions/sandbox_operation/sql/due_script_mailboxes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DueScriptMailboxesRow {
  DueScriptMailboxesRow(
    turn_id: String,
    sandbox_name: String,
    mailbox_path: String,
  )
}

/// A terminal turn cannot admit further work, but a previously admitted
/// command can still launch its worker. An erased turn has no admissions left.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn due_script_mailboxes(
  db: pog.Connection,
) -> Result(pog.Returned(DueScriptMailboxesRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use sandbox_name <- decode.field(1, decode.string)
    use mailbox_path <- decode.field(2, decode.string)
    decode.success(DueScriptMailboxesRow(turn_id:, sandbox_name:, mailbox_path:))
  }

  "-- A terminal turn cannot admit further work, but a previously admitted
-- command can still launch its worker. An erased turn has no admissions left.
with due as (
  select
    m.turn_id,
    m.sandbox_name,
    m.mailbox_path,
    statement_timestamp() - t.finished_at as over_for
  from sessions.script_mailbox m
  left join sessions.turn t on t.turn_id = m.turn_id
  where m.next_attempt_at <= statement_timestamp()
    and t.state is distinct from 'running'
    and not exists (
      select 1 from sessions.sandbox_operation o
      where o.turn_id = m.turn_id and o.finished_at is null
    )
  order by m.next_attempt_at, m.turn_id, m.sandbox_name, m.mailbox_path
  limit 8
  for update of m skip locked
)
-- Rotate the batch before contacting the launcher. If the hub disappears,
-- the same identities become due again without holding up later ones. The pause
-- is as long as the turn is over, so each is about twice the last one: a
-- stopped sandbox may stay so for days. An erased turn has no such time and
-- waits an hour.
update sessions.script_mailbox m
set next_attempt_at = statement_timestamp()
  + greatest(interval '2 seconds', least(interval '1 hour', due.over_for))
from due
where (m.turn_id, m.sandbox_name, m.mailbox_path)
  = (due.turn_id, due.sandbox_name, due.mailbox_path)
returning m.turn_id, m.sandbox_name, m.mailbox_path;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `ended_sandboxes` query
/// defined in `./src/sessions/sandbox_operation/sql/ended_sandboxes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EndedSandboxesRow {
  EndedSandboxesRow(
    turn_id: String,
    session_id: String,
    name: String,
    settled: Bool,
  )
}

/// Sandboxes of one turn whose turn ended and that are not marked removed.
/// `settled`: no admitted operation can still reach the driver and bring the
/// sandbox back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn ended_sandboxes(
  db: pog.Connection,
) -> Result(pog.Returned(EndedSandboxesRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use settled <- decode.field(3, decode.bool)
    decode.success(EndedSandboxesRow(turn_id:, session_id:, name:, settled:))
  }

  "-- Sandboxes of one turn whose turn ended and that are not marked removed.
-- `settled`: no admitted operation can still reach the driver and bring the
-- sandbox back.
select t.turn_id, t.session_id, sessions.turn_sandbox(t.turn_id) as name, not exists (
    select 1 from sessions.sandbox_operation o
    where o.turn_id = t.turn_id and o.finished_at is null
  ) as settled
from sessions.turn t
where t.sandbox_name = sessions.turn_sandbox(t.turn_id) and t.sandbox_removed_at is null
  and t.state <> 'running'
order by t.turn_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_admission` query
/// defined in `./src/sessions/sandbox_operation/sql/find_admission.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindAdmissionRow {
  FindAdmissionRow(operation_id: String)
}

/// Runs the `find_admission` query
/// defined in `./src/sessions/sandbox_operation/sql/find_admission.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_admission(
  db: pog.Connection,
  operation_id: String,
  sandbox_name: String,
  arg_3: String,
  turn_id: String,
  arg_5: Int,
) -> Result(pog.Returned(FindAdmissionRow), pog.QueryError) {
  let decoder = {
    use operation_id <- decode.field(0, decode.string)
    decode.success(FindAdmissionRow(operation_id:))
  }

  "select operation_id from sessions.sandbox_operation
where operation_id = $1 and sandbox_name = $2 and action = $3::text
  and turn_id = $4 and claim_number = $5;
"
  |> pog.query
  |> pog.parameter(pog.text(operation_id))
  |> pog.parameter(pog.text(sandbox_name))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.int(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `finish` query
/// defined in `./src/sessions/sandbox_operation/sql/finish.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FinishRow {
  FinishRow(operation_id: String)
}

/// A late finish never looks up the current owner or clears any other operation.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn finish(
  db: pog.Connection,
  operation_id: String,
) -> Result(pog.Returned(FinishRow), pog.QueryError) {
  let decoder = {
    use operation_id <- decode.field(0, decode.string)
    decode.success(FinishRow(operation_id:))
  }

  "-- A late finish never looks up the current owner or clears any other operation.
update sessions.sandbox_operation set finished_at = clock_timestamp()
where operation_id = $1 and finished_at is null
returning operation_id;
"
  |> pog.query
  |> pog.parameter(pog.text(operation_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Nothing of the launcher of a restored database is still on its way.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn finish_all(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Nothing of the launcher of a restored database is still on its way.
update sessions.sandbox_operation set finished_at = clock_timestamp()
where finished_at is null;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The launcher verified the mailbox was cleared or its sandbox was absent.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_script_mailbox(
  db: pog.Connection,
  turn_id: String,
  sandbox_name: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The launcher verified the mailbox was cleared or its sandbox was absent.
delete from sessions.script_mailbox
where turn_id = $1 and sandbox_name = $2 and mailbox_path = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(sandbox_name))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_command` query
/// defined in `./src/sessions/sandbox_operation/sql/lock_command.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockCommandRow {
  LockCommandRow(operation_id: String)
}

/// Finish and withdrawal cannot close this command until the hub has recorded
/// its own hold. If either won the race, the command no longer matches.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_command(
  db: pog.Connection,
  operation_id: String,
  sandbox_name: String,
  turn_id: String,
  claim_number: Int,
) -> Result(pog.Returned(LockCommandRow), pog.QueryError) {
  let decoder = {
    use operation_id <- decode.field(0, decode.string)
    decode.success(LockCommandRow(operation_id:))
  }

  "-- Finish and withdrawal cannot close this command until the hub has recorded
-- its own hold. If either won the race, the command no longer matches.
select operation_id from sessions.sandbox_operation
where operation_id = $1 and sandbox_name = $2 and turn_id = $3
  and claim_number = $4 and action = 'command' and finished_at is null
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(operation_id))
  |> pog.parameter(pog.text(sandbox_name))
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.int(claim_number))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_named` query
/// defined in `./src/sessions/sandbox_operation/sql/lock_named.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockNamedRow {
  LockNamedRow(session_id: String)
}

/// The sessions of a sandbox name. Holding them, no message opens a turn there.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_named(
  db: pog.Connection,
  sandbox_name: String,
) -> Result(pog.Returned(LockNamedRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(LockNamedRow(session_id:))
  }

  "-- The sessions of a sandbox name. Holding them, no message opens a turn there.
select session_id from sessions.session where sandbox_name = $1 for update;
"
  |> pog.query
  |> pog.parameter(pog.text(sandbox_name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `mark_removed` query
/// defined in `./src/sessions/sandbox_operation/sql/mark_removed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MarkRemovedRow {
  MarkRemovedRow(turn_id: String)
}

/// The sandbox of this turn alone is gone.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_removed(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(MarkRemovedRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(MarkRemovedRow(turn_id:))
  }

  "-- The sandbox of this turn alone is gone.
update sessions.turn
set sandbox_removed_at = clock_timestamp()
where turn_id = $1 and sandbox_name = sessions.turn_sandbox(turn_id)
  and state <> 'running' and sandbox_removed_at is null
returning turn_id;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `named_in_use` query
/// defined in `./src/sessions/sandbox_operation/sql/named_in_use.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NamedInUseRow {
  NamedInUseRow(turn_id: String)
}

/// A turn that still runs or waits in a session of this sandbox name, or an
/// operation on the sandbox that has not ended.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn named_in_use(
  db: pog.Connection,
  s_andbox_name: String,
) -> Result(pog.Returned(NamedInUseRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    decode.success(NamedInUseRow(turn_id:))
  }

  "-- A turn that still runs or waits in a session of this sandbox name, or an
-- operation on the sandbox that has not ended.
select t.turn_id
from sessions.turn t
join sessions.session s on s.session_id = t.session_id
where s.sandbox_name = $1 and t.state = 'running'
union all
select o.turn_id
from sessions.sandbox_operation o
where o.sandbox_name = $1 and o.finished_at is null
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(s_andbox_name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `parked_script_sandboxes` query
/// defined in `./src/sessions/sandbox_operation/sql/parked_script_sandboxes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ParkedScriptSandboxesRow {
  ParkedScriptSandboxesRow(sandbox_name: String)
}

/// A program whose turn waits keeps its place in the processes of the sandbox.
/// A turn that a pause holds has no end to wait for, so it keeps nothing awake.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn parked_script_sandboxes(
  db: pog.Connection,
) -> Result(pog.Returned(ParkedScriptSandboxesRow), pog.QueryError) {
  let decoder = {
    use sandbox_name <- decode.field(0, decode.string)
    decode.success(ParkedScriptSandboxesRow(sandbox_name:))
  }

  "-- A program whose turn waits keeps its place in the processes of the sandbox.
-- A turn that a pause holds has no end to wait for, so it keeps nothing awake.
select distinct m.sandbox_name
from sessions.script_mailbox m
join sessions.turn t on t.turn_id = m.turn_id
where t.state = 'running'
  and t.waiting_until > clock_timestamp()
  and t.waiting_until < 'infinity'
order by m.sandbox_name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `personal_sandboxes` query
/// defined in `./src/sessions/sandbox_operation/sql/personal_sandboxes.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PersonalSandboxesRow {
  PersonalSandboxesRow(sandbox_name: String)
}

/// The sandboxes that keep a disk: every one that a session names. ':turn' says
/// that each turn gets a sandbox of its own, which is removed with its files.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn personal_sandboxes(
  db: pog.Connection,
) -> Result(pog.Returned(PersonalSandboxesRow), pog.QueryError) {
  let decoder = {
    use sandbox_name <- decode.field(0, decode.string)
    decode.success(PersonalSandboxesRow(sandbox_name:))
  }

  "-- The sandboxes that keep a disk: every one that a session names. ':turn' says
-- that each turn gets a sandbox of its own, which is removed with its files.
select distinct sandbox_name
from sessions.session
where sandbox_name <> ':turn'
order by sandbox_name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Later turns of these sessions get sandboxes of their own.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn release_named(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Later turns of these sessions get sandboxes of their own.
update sessions.session set sandbox_name = ':turn' where sandbox_name = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Called in the journal transaction under the live claim lock. A wait can
/// release the stored sandbox name, so remember the binding before it can.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remember_script_mailboxes(
  db: pog.Connection,
  t_urn_id: String,
  arg_2: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Called in the journal transaction under the live claim lock. A wait can
-- release the stored sandbox name, so remember the binding before it can.
insert into sessions.script_mailbox (turn_id, sandbox_name, mailbox_path)
select t.turn_id, t.sandbox_name, mailboxes.path
from sessions.turn t
cross join unnest($2::text[]) as mailboxes(path)
where t.turn_id = $1 and t.sandbox_name <> ''
on conflict (turn_id, sandbox_name, mailbox_path) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(t_urn_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_stuck` query
/// defined in `./src/sessions/sandbox_operation/sql/take_stuck.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeStuckRow {
  TakeStuckRow(
    operation_id: String,
    sandbox_name: String,
    turn_id: String,
    session_id: String,
  )
}

/// Takes the sandbox that has waited longest for the end of work whose turn no
/// longer runs it. Every open operation there has to be older than $1 seconds:
/// a younger one may still end by itself, or is an earlier take. The new
/// operation keeps every other turn out while the sandbox is being stopped, also
/// if the old ones are reported finished meanwhile. Turn before operation, as
/// everywhere.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_stuck(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(TakeStuckRow), pog.QueryError) {
  let decoder = {
    use operation_id <- decode.field(0, decode.string)
    use sandbox_name <- decode.field(1, decode.string)
    use turn_id <- decode.field(2, decode.string)
    use session_id <- decode.field(3, decode.string)
    decode.success(TakeStuckRow(
      operation_id:,
      sandbox_name:,
      turn_id:,
      session_id:,
    ))
  }

  "-- Takes the sandbox that has waited longest for the end of work whose turn no
-- longer runs it. Every open operation there has to be older than $1 seconds:
-- a younger one may still end by itself, or is an earlier take. The new
-- operation keeps every other turn out while the sandbox is being stopped, also
-- if the old ones are reported finished meanwhile. Turn before operation, as
-- everywhere.
with stuck as (
  select o.sandbox_name, min(o.turn_id) as turn_id
  from sessions.sandbox_operation o
  join sessions.turn t on t.turn_id = o.turn_id
  where o.finished_at is null
  group by o.sandbox_name
  having bool_and(
    o.admitted_at < clock_timestamp() - make_interval(secs => $1::int)
    -- A lease that ended never lives again: the next claim has a new number. A
    -- turn that waits for a person has none.
    and (t.state <> 'running' or t.claim_number <> o.claim_number
      or t.lease_expires_at <= clock_timestamp())
  )
  order by min(o.admitted_at), o.sandbox_name
  limit 1
), parent as (
  select t.turn_id, t.session_id, stuck.sandbox_name
  from stuck
  join sessions.turn t on t.turn_id = stuck.turn_id
  for key share of t skip locked
), held as (
  -- Waits for a finish that is being written, and then finds nothing.
  select parent.turn_id, parent.sandbox_name, o.claim_number
  from parent
  join sessions.sandbox_operation o on o.sandbox_name = parent.sandbox_name
  where o.finished_at is null
  for update of o
), taken as (
  insert into sessions.sandbox_operation
    (operation_id, sandbox_name, turn_id, claim_number, action)
  select replace(gen_random_uuid()::text, '-', ''), held.sandbox_name,
    held.turn_id, min(held.claim_number), 'stop'
  from held
  group by held.sandbox_name, held.turn_id
  returning operation_id, sandbox_name, turn_id
)
select taken.operation_id, taken.sandbox_name, taken.turn_id, parent.session_id
from taken
join parent on parent.turn_id = taken.turn_id;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `unconfirmed_operation` query
/// defined in `./src/sessions/sandbox_operation/sql/unconfirmed_operation.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UnconfirmedOperationRow {
  UnconfirmedOperationRow(unconfirmed: Int)
}

/// A launcher operation can outlive its worker and the turn itself.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn unconfirmed_operation(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(UnconfirmedOperationRow), pog.QueryError) {
  let decoder = {
    use unconfirmed <- decode.field(0, decode.int)
    decode.success(UnconfirmedOperationRow(unconfirmed:))
  }

  "-- A launcher operation can outlive its worker and the turn itself.
select 1 as unconfirmed
from sessions.sandbox_operation
where turn_id = $1 and finished_at is null
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `withdraw` query
/// defined in `./src/sessions/sandbox_operation/sql/withdraw.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WithdrawRow {
  WithdrawRow(operation_id: String)
}

/// Closes an admission that the launcher did not hear about, or stores it closed,
/// so that one that is still on its way finds its id spent. The lease, the claim
/// and the state of the turn do not matter: nothing runs by this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn withdraw(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  t_urn_id: String,
  t_session_id: String,
  arg_5: Int,
  arg_6: String,
) -> Result(pog.Returned(WithdrawRow), pog.QueryError) {
  let decoder = {
    use operation_id <- decode.field(0, decode.string)
    decode.success(WithdrawRow(operation_id:))
  }

  "-- Closes an admission that the launcher did not hear about, or stores it closed,
-- so that one that is still on its way finds its id spent. The lease, the claim
-- and the state of the turn do not matter: nothing runs by this.
insert into sessions.sandbox_operation as stored
  (operation_id, sandbox_name, turn_id, claim_number, action, finished_at)
select $1, $6::text, t.turn_id, $5, $2::text, clock_timestamp()
from sessions.turn t
where t.turn_id = $3 and t.session_id = $4 and $6 <> ''
  and $2 in ('command', 'start', 'stop', 'state')
on conflict (operation_id) do update set finished_at = excluded.finished_at
where stored.finished_at is null and stored.sandbox_name = excluded.sandbox_name
  and stored.turn_id = excluded.turn_id and stored.action = excluded.action
  and stored.claim_number = excluded.claim_number
returning operation_id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(t_urn_id))
  |> pog.parameter(pog.text(t_session_id))
  |> pog.parameter(pog.int(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
