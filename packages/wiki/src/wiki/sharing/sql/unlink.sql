delete from wiki.project_link l using wiki.page p
where p.id = $1 and p.scope = $2 and l.page_id = p.id;
