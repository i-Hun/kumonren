-- Current authored text only. Keep empty pages for the missing citation check.
select p.id, p.title, p.confirmed_at at time zone 'utc' as confirmed_at,
       coalesce(array_agg(s.text order by s.position) filter (where s.page_id is not null), '{}') as texts,
       coalesce(array_agg(s.source order by s.position) filter (where s.page_id is not null), '{}') as citations
from wiki.page p left join wiki.statement s on s.page_id = p.id and s.number = p.version
where p.scope = $1 and not p.deleted and p.title <> ''
group by p.id order by lower(p.title), p.id;
