with target as (
  select t.scope from wiki.switch t join wiki.switch i on i.scope = 'installation'
  where t.scope = $1 and t.enabled and i.enabled for update of t for share of i
), changed as (
  update wiki.switch set guidance = $2
  where scope in (select scope from target) and guidance <> $2
  returning scope
), dirty as (
  update wiki.project_link set processed = 0, lease = '', available_at = clock_timestamp()
  where team in (select scope from changed) returning page_id
), cleared as (
  delete from wiki.contribution where page_id in (select page_id from dirty)
)
select scope from target;
