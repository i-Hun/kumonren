-- Turns by what happens to them now. A turn is queued when no engine holds it
-- and one may take it; its age counts from the moment it became free.
with turns as (
  select
    case
      when state <> 'running' then state
      when waiting_until > clock_timestamp() then 'waiting'
      when stop_requested_at is null
        and (claim_key is null or lease_expires_at <= clock_timestamp())
        then 'queued'
      else 'claimed'
    end as phase,
    greatest(created_at, lease_expires_at, waiting_until) as free_since
  from sessions.turn
)
select
  count(*) filter (where phase = 'queued') as queued,
  count(*) filter (where phase = 'claimed') as claimed,
  count(*) filter (where phase = 'waiting') as waiting,
  count(*) filter (where phase = 'done') as done,
  count(*) filter (where phase = 'failed') as failed,
  count(*) filter (where phase = 'stopped') as stopped,
  coalesce(
    floor(extract(epoch from clock_timestamp()
      - min(free_since) filter (where phase = 'queued'))),
    0
  )::bigint as queue_age_seconds
from turns;
