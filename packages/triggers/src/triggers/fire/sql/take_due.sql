-- Locks the due triggers that no other hub holds, and leaves the rest to it.
select
  id,
  coalesce(cron, '') as cron,
  coalesce(zone, '') as zone,
  extract(epoch from next_at)::bigint as next_at,
  next_wall
from triggers.trigger
where removed_at is null and not paused and next_at <= to_timestamp($1::bigint)
order by next_at
limit 100
for update skip locked;
