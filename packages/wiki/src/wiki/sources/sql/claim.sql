with due as (
  select s.id from wiki.source s
  join wiki.switch t on t.scope = s.scope and t.enabled
  join wiki.switch i on i.scope = 'installation' and i.enabled
  where s.owner_id <> '' and s.available_at <= now()
  order by s.available_at, s.id limit 1 for update of s skip locked
)
update wiki.source s set lease = lease + 1, available_at = clock_timestamp() + interval '2 minutes'
from due where s.id = due.id
returning s.id, s.scope, s.server, s.kind, s.owner_id, s.place, s.position_token, s.lease;
