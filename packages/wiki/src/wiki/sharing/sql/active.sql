select l.page_id from wiki.project_link l
join wiki.page p on p.id = l.page_id
join wiki.switch s on s.scope = p.scope and s.enabled and not s.paused
join wiki.switch t on t.scope = l.team and t.enabled
join wiki.switch i on i.scope = 'installation' and i.enabled
where l.page_id = $1 and l.lease = $2 and l.team = $3 and p.scope = $4
  and p.version = $5 and t.guidance = $6 and l.processed <> p.version
  and not p.deleted and p.title <> '' and p.kind = 'project' and p.agent = ''
  and l.available_at > clock_timestamp()
for share of p, s, t, i for update of l;
