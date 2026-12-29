with candidate as (
  select l.page_id, p.scope, p.version, t.guidance
  from wiki.project_link l join wiki.page p on p.id = l.page_id
  join wiki.switch s on s.scope = p.scope and s.enabled and not s.paused
  join wiki.switch t on t.scope = l.team and t.enabled
  join wiki.switch i on i.scope = 'installation' and i.enabled
  where l.processed <> p.version and l.available_at <= clock_timestamp()
    and not p.deleted and p.title <> '' and p.kind = 'project' and p.agent = ''
    and p.scope like 'personal/%'
  order by l.available_at, l.page_id limit 1 for update of l skip locked
)
update wiki.project_link l set lease = gen_random_uuid()::text,
  available_at = clock_timestamp() + interval '5 minutes'
from candidate c where l.page_id = c.page_id
returning l.page_id, l.team, l.lease, c.scope, c.version, c.guidance;
