-- Lock the parent of the first candidate; recheck eligibility in a fresh
-- statement before giving the turn to an engine. A turn keeps the sandbox of
-- its first claim. Without sandboxes ($1 is false) every turn has the empty
-- name. A turn that began with it keeps it even if sandboxes are switched on.
--
-- Idle engines ask all the time, and a queue may be long. So the statement says
-- in which order to look, and no estimate of the planner changes it: the queue
-- is a query of its own, and a lateral query with a lock is asked once for each
-- turn of it. The first turn that is free and whose session can be locked ends
-- the walk. The checks are inside of the lateral query, below its lock: the
-- session of a turn that fails one is never locked.
--
-- People come first by `claim_order`. An engine that has few workers left asks
-- for their turns only ($3 is false). More than $2 automated turns of one person
-- at work keep a new one waiting, never one that an engine had before: it goes
-- on when its answer or its helpers are there.
select
  queue.turn_id,
  parent.main_sandbox,
  parent.sandbox_name,
  case when queue.claim_key is null then coalesce(queue.automated_for, '') else '' end
    as counts_for
from (
  select t.turn_id, t.session_id, t.claim_order, t.created_at, t.claim_key, t.sandbox_name,
    t.automated_for
  from sessions.turn t
  where t.state = 'running'
    and t.stop_requested_at is null
    and (t.claim_key is null or t.lease_expires_at <= clock_timestamp())
    -- A turn that waits for a person is nobody's until the deadline.
    and (t.waiting_until is null or t.waiting_until <= clock_timestamp())
    -- A turn that began in a sandbox needs sandboxes. While it waited for a
    -- person it gave up the name, so a claimed turn without a name began in one
    -- too.
    and ($1::bool or t.sandbox_name = ''
      or (t.sandbox_name is null and t.claim_key is null))
    and ($3::bool or t.automated_for is null)
    -- With <> ALL (ARRAY(...)), PostgreSQL 18 estimated one row for 10,001
    -- turns of one person and sorted the whole queue. NOT IN keeps the ordered
    -- index scan possible; automated_at_work excludes null and empty names.
    and (t.automated_for is null or t.claim_key is not null
      or t.automated_for not in (
        select person from sessions.automated_at_work where turns > $2::int
      ))
  order by t.claim_order, t.created_at, t.turn_id
  -- Every turn. A limit, even this one, lets the planner prefer a start without
  -- a sort, so the walk follows turn_running and reads no more than it needs.
  limit 9223372036854775807
) queue
cross join lateral (
  select s.sandbox_name as main_sandbox, chosen.name as sandbox_name
  from sessions.session s
  cross join lateral (
    -- A new conversation without files on its person's busy disk can work
    -- beside it in a sandbox of its own. Not beside the disk of a task, whose
    -- name starts with 'c-': its attempts need the files and wait.
    select case
      when not $1::bool then ''
      when queue.sandbox_name is null and queue.claim_key is null
        and not starts_with(s.sandbox_name, 'c-')
        and exists (
          select 1 from sessions.turn busy
          where busy.sandbox_name = s.sandbox_name and busy.sandbox_name <> ''
            and busy.state = 'running' and busy.turn_id <> queue.turn_id
        )
        and not exists (
          select 1 from sessions.turn earlier
          join sessions.sandbox_operation used on used.turn_id = earlier.turn_id
          where earlier.session_id = queue.session_id
            and used.sandbox_name = s.sandbox_name and used.action = 'command'
        )
      then sessions.turn_sandbox(queue.turn_id)
      else coalesce(queue.sandbox_name, s.sandbox_name)
    end as name
    -- Without this the planner would choose anew at every use of the name.
    offset 0
  ) chosen
  where s.session_id = queue.session_id
    -- Skip blocked candidates before taking locks or writing a provisional
    -- lease. Nothing blocks a turn without a sandbox.
    and (not $1::bool or queue.sandbox_name = '' or not exists (
      select 1 from sessions.sandbox_operation pending
      where pending.sandbox_name = chosen.name
        and pending.finished_at is null
        and pending.turn_id <> queue.turn_id
    ))
    -- Only this turn may resume in a busy sandbox. Reports use no sandbox. The
    -- empty name is no sandbox, so `<> ''` keeps a turn with it free. It is
    -- also what lets the index one_running_turn_per_sandbox answer.
    and (not $1::bool or not exists (
      select 1 from sessions.turn busy
      where busy.sandbox_name = chosen.name
        and busy.sandbox_name <> ''
        and busy.state = 'running'
        and busy.turn_id <> queue.turn_id
    ))
    -- A pre-upgrade engine could only have held the local sandbox. Don't
    -- start another local turn behind it, even if its parent is locked.
    and (not $1::bool
      or chosen.name <> 'local'
      or not exists (
        select 1 from sessions.turn busy
        where busy.state = 'running' and busy.turn_id <> queue.turn_id
          and busy.sandbox_name is null and busy.claim_key is not null
          and busy.waiting_until is null
          and (queue.claim_key is null
            or busy.lease_expires_at > clock_timestamp())
      ))
    -- The turns of a team have no person whose sandbox they stand beside.
    and (chosen.name <> sessions.turn_sandbox(queue.turn_id)
      or s.sandbox_name = ':turn'
      or sessions.turns_beside(s.sandbox_name, queue.turn_id) < $2::int)
  for update of s skip locked
) parent
order by queue.claim_order, queue.created_at, queue.turn_id
limit 1;
