-- The person comes first, as everywhere: two orders of locks could meet.
with vouched as (
  update people.person p
  set
    name = $3,
    confirmed_at = clock_timestamp()
  from people.browser_session s
  where s.id = $1 and p.id = s.person_id and p.disabled_at is null
  returning p.id
)
update people.browser_session s
set
  refresh_token = $2,
  confirmed_at = clock_timestamp(),
  seen_at = clock_timestamp(),
  asking_since = null
from vouched
where s.id = $1 and s.person_id = vouched.id
returning true as kept;
