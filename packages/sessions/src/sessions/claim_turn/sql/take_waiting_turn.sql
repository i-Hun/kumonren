-- Lock the parent of the oldest candidate; recheck eligibility in a fresh
-- statement before giving the turn to an engine. A turn keeps the sandbox of
-- its first claim, before that it is the one of its session. Without sandboxes
-- ($1 is false) every turn has the empty name. A turn that began with it keeps
-- it: sandboxes switched on later are for the next turn.
select
  t.turn_id,
  case when $1::bool
    then coalesce(t.sandbox_name, s.sandbox_name)
    else ''
  end as sandbox_name
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
where t.state = 'running'
  and t.stop_requested_at is null
  and (t.claim_key is null or t.lease_expires_at <= clock_timestamp())
  -- A turn that waits for a person is nobody's until the deadline.
  and (t.waiting_until is null or t.waiting_until <= clock_timestamp())
  -- A turn that began in a sandbox needs sandboxes. While it waited for a person
  -- it gave up the name, so a claimed turn without a name began in one too.
  and ($1::bool or t.sandbox_name = ''
    or (t.sandbox_name is null and t.claim_key is null))
  -- Skip blocked candidates before taking locks or writing a provisional lease.
  -- Nothing blocks a turn without a sandbox.
  and (not $1::bool or t.sandbox_name = '' or not exists (
    select 1 from sessions.sandbox_operation pending
    where pending.sandbox_name = coalesce(t.sandbox_name, s.sandbox_name)
      and pending.finished_at is null
      and pending.turn_id <> t.turn_id
  ))
  -- Only this turn may resume in a busy sandbox. Reports use no sandbox.
  -- A pre-upgrade engine could only have held the local sandbox. Don't
  -- start another local turn behind it, even if its parent is locked.
  and (not $1::bool or t.sandbox_name = '' or not exists (
    select 1 from sessions.turn busy
    where busy.state = 'running' and busy.turn_id <> t.turn_id
      and (busy.sandbox_name = coalesce(t.sandbox_name, s.sandbox_name)
        or (coalesce(t.sandbox_name, s.sandbox_name) = 'local'
          and busy.sandbox_name is null and busy.claim_key is not null
          and busy.waiting_until is null
          and (t.claim_key is null or busy.lease_expires_at > clock_timestamp())))
  ))
order by t.created_at, t.turn_id
limit 1
for update of s skip locked;
