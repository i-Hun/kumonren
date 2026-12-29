select s.number, s.text, s.source, s.by_person, s.topic,
       coalesce(to_char(e.source_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), '') as source_time
from wiki.statement s
join wiki.page p on p.id = s.page_id
left join wiki.evidence e on s.topic <> '' and e.scope = p.scope and e.source = s.source
where s.page_id = $1
order by s.number desc, s.position;
