-- Removing consent never needs an enabled wiki or a current membership.
with locked as (
  select l.page_id, l.team, l.project from wiki.project_link l
  join wiki.page p on p.id = l.page_id
  join wiki.contribution c on c.page_id = l.page_id
  where c.id = $1 and p.scope = $2 for update of l
), gone as (
  delete from wiki.contribution c using locked l
  where c.id = $1 and c.page_id = l.page_id
  returning c.page_id, l.team, l.project, c.field, c.value
)
insert into wiki.veto (page_id, digest)
select page_id, sha256(convert_to(team || '/' || project || '/' || field || '/' || value, 'UTF8'))
from gone;
