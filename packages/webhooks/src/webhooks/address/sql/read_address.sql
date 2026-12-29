-- The address of a key. An empty time means that it does not fail.
select
  url,
  coalesce(
    to_char(failing_since at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    ''
  ) as failing_since
from webhooks.address
where key_id = $1;
