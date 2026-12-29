-- Hold the trigger through insertion. After waiting for a pause, PostgreSQL
-- returns the updated row so the receiver checks the new paused flag.
select
  t.check_kind,
  coalesce(t.check_header, '') as check_header,
  t.salt,
  coalesce(t.only_field, '') as only_field,
  coalesce(t.only_values, '{}') as only_values,
  t.paused,
  (
    select count(*) from triggers.run r
    where r.trigger_id = t.id and r.state = 'due'
  ) as waiting
from triggers.trigger t
where t.id = $1 and t.removed_at is null and t.check_kind is not null
for no key update of t;
