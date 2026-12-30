-- Take the trigger lock used by tick resolution before reading its deadline.
select paused, check_kind is not null as waits_for_events,
  coalesce(cron, '') as cron, coalesce(zone, '') as zone,
  coalesce(extract(epoch from next_at)::bigint, 0) as next_at
from triggers.trigger
where id = $1 and person_id = $2 and removed_at is null
for update;
