with permitted as (
  select l.page_id from wiki.project_link l
  join wiki.page p on p.id = l.page_id and p.version = l.processed
  join wiki.switch s on s.scope = p.scope and s.enabled
  join wiki.switch t on t.scope = l.team and t.enabled
  join wiki.switch i on i.scope = 'installation' and i.enabled
  where p.scope = $2 and not p.deleted and l.team = $3
    and exists (select 1 from wiki.contribution c where c.id = $1 and c.page_id = l.page_id)
  for share of p, s, t, i for update of l
)
update wiki.contribution set published = true,
  decided_at = case when published then decided_at else clock_timestamp() end
where id = $1 and page_id in (select page_id from permitted);
