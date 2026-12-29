insert into wiki.contribution (page_id, field, value, published)
select l.page_id, f.field, f.value, not l.review
from wiki.project_link l cross join unnest($2::text[], $3::text[]) as f(field, value)
where l.page_id = $1 and not exists (
  select 1 from wiki.veto v where v.page_id = l.page_id and v.digest =
    sha256(convert_to(l.team || '/' || l.project || '/' || f.field || '/' || f.value, 'UTF8'))
)
on conflict do nothing;
