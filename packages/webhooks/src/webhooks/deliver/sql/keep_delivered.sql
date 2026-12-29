-- The program has the notice, so its address works.
with delivered as (
  update webhooks.notice
  set delivered_at = now()
  where key_id = $1 and number = $2
  returning key_id
)
update webhooks.address a
set failing_since = null, paused_until = null
from delivered d
where a.key_id = d.key_id and a.failing_since is not null;
