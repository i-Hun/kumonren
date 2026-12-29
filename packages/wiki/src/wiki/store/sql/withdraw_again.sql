-- The page of a backup may still quote what a person took out since. A source
-- that was withdrawn before the backup keeps what the person left of it.
with marked as (
  insert into wiki.withdrawn (page_id, source)
  select id, $2 from wiki.page where id = $1
  on conflict do nothing
  returning page_id, source
),
dropped as (
  delete from wiki.statement as s
  using wiki.page as p, marked as m
  where p.id = m.page_id and s.page_id = p.id and s.number = p.version
    and s.source = m.source and not s.by_person
)
select count(*)::int as marked from marked;
