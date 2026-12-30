-- Read the plan under the lock so a pending revision cannot change it before resume.
select paused,
  coalesce(cron, '') as cron,
  coalesce(zone, '') as zone,
  coalesce(extract(epoch from next_at)::bigint, 0) as next_at,
  check_kind is not null as event,
  coalesce(definition_version, 0) as definition_version
from triggers.trigger
where id = nullif($1, '') and person_id = $2 and removed_at is null
for update;
