-- Turns by what happens to them now: the running ones and those that ended in
-- the last 15 minutes, so the history is not read. A turn is queued when no
-- engine holds it and one would take it now; its age counts from the moment it
-- became free. A free turn that no engine may take is blocked. The rules and the
-- choice of the sandbox are those of claim_turn/sql/take_waiting_turn.sql:
-- without sandboxes $1 is false, and $2 turns of a person may work beside the
-- disk that is busy, or beside another automated one.
with turns as (
  select
    case
      when t.waiting_until > clock_timestamp() then 'waiting'
      when t.stop_requested_at is not null
        or (t.claim_key is not null and t.lease_expires_at > clock_timestamp())
        then 'claimed'
      when ($1::bool or t.sandbox_name = ''
          or (t.sandbox_name is null and t.claim_key is null))
        and (not $1::bool or t.sandbox_name = '' or not exists (
          select 1 from sessions.sandbox_operation pending
          where pending.sandbox_name = chosen.name
            and pending.finished_at is null
            and pending.turn_id <> t.turn_id
        ))
        and (not $1::bool or t.sandbox_name = '' or not exists (
          select 1 from sessions.turn busy
          where busy.state = 'running' and busy.turn_id <> t.turn_id
            and (busy.sandbox_name = chosen.name
              or (chosen.name = 'local'
                and busy.sandbox_name is null and busy.claim_key is not null
                and busy.waiting_until is null
                and (t.claim_key is null
                  or busy.lease_expires_at > clock_timestamp())))
        ))
        and (chosen.name <> sessions.turn_sandbox(t.turn_id)
          or s.sandbox_name = ':turn'
          or sessions.turns_beside(s.sandbox_name, t.turn_id) < $2::int)
        -- Match the claim query: PostgreSQL 18 underestimates a single
        -- person's backlog with an array. automated_at_work has no null names.
        and (t.automated_for is null or t.claim_key is not null
          or t.automated_for not in (
            select person from sessions.automated_at_work where turns > $2::int
          ))
        then 'queued'
      else 'blocked'
    end as phase,
    greatest(t.created_at, t.lease_expires_at, t.waiting_until) as free_since
  from sessions.turn t
  join sessions.session s on s.session_id = t.session_id
  cross join lateral (
    select case
      when not $1::bool then ''
      when t.sandbox_name is null and t.claim_key is null
        and not starts_with(s.sandbox_name, 'c-')
        and exists (
          select 1 from sessions.turn busy
          where busy.sandbox_name = s.sandbox_name and busy.sandbox_name <> ''
            and busy.state = 'running' and busy.turn_id <> t.turn_id
        )
        and not exists (
          select 1 from sessions.turn earlier
          join sessions.sandbox_operation used on used.turn_id = earlier.turn_id
          where earlier.session_id = t.session_id
            and used.sandbox_name = s.sandbox_name and used.action = 'command'
        )
      then sessions.turn_sandbox(t.turn_id)
      else coalesce(t.sandbox_name, s.sandbox_name)
    end as name
    offset 0
  ) chosen
  where t.state = 'running'
  union all
  -- now() and not clock_timestamp(): only a stable time can use the index.
  select state as phase, null as free_since
  from sessions.turn
  where finished_at > now() - interval '15 minutes'
)
select
  count(*) filter (where phase = 'queued') as queued,
  count(*) filter (where phase = 'claimed') as claimed,
  count(*) filter (where phase = 'waiting') as waiting,
  count(*) filter (where phase = 'blocked') as blocked,
  count(*) filter (where phase = 'done') as done,
  count(*) filter (where phase = 'failed') as failed,
  count(*) filter (where phase = 'stopped') as stopped,
  coalesce(
    floor(extract(epoch from clock_timestamp()
      - min(free_since) filter (where phase = 'queued'))),
    0
  )::bigint as queue_age_seconds
from turns;
