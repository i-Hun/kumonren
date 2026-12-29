select l.page_id, l.team, l.project, l.review, coalesce(c.id, '') as id,
  coalesce(c.field, '') as field, coalesce(c.value, '') as value,
  coalesce(c.published, false) as published
from wiki.project_link l join wiki.page p on p.id = l.page_id
left join wiki.contribution c on c.page_id = l.page_id and p.version = l.processed
where p.scope = $1 and not p.deleted and p.title <> ''
order by l.page_id, c.field, c.value;
