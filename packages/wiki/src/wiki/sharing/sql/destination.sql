select l.team from wiki.contribution c
join wiki.project_link l on l.page_id = c.page_id
join wiki.page p on p.id = l.page_id
where c.id = $1 and p.scope = $2 and not p.deleted and p.version = l.processed;
