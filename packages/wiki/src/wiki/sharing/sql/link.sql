-- Lock the source against deletion and the team against guidance changes.
with eligible as (
  select p.id from wiki.page p
  join wiki.switch s on s.scope = p.scope and s.enabled
  join wiki.switch t on t.scope = $3 and t.enabled
  join wiki.switch i on i.scope = 'installation' and i.enabled
  where p.id = $1 and p.scope = $2 and p.scope like 'personal/%'
    and not p.deleted and p.title <> '' and p.kind = 'project' and p.agent = ''
  for share of p, s, t, i
), linked as (
  insert into wiki.project_link (page_id, team, project, review)
  select id, $3, $4, $5 from eligible
  on conflict (page_id) do update set team = excluded.team, project = excluded.project,
    review = excluded.review, processed = 0, lease = '', available_at = clock_timestamp(),
    alias_id = excluded.alias_id
  where (wiki.project_link.team, wiki.project_link.project, wiki.project_link.review)
    <> (excluded.team, excluded.project, excluded.review)
  returning page_id
), cleared as (
  delete from wiki.contribution where page_id in (select page_id from linked)
)
select id from eligible;
