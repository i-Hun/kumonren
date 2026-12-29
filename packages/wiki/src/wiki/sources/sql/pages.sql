select p.id, s.server, s.kind, s.place, p.item, p.revision, p.title, p.body, p.url
from wiki.source s join wiki.source_item p on p.source_id = s.id
where s.scope = $1 and p.id > $2
order by p.id limit 11;
