-- The messages of runs with a script in this session, with their scripts.
select coalesce(r.message, '') as message, t.script
from triggers.run r
join triggers.trigger t on t.id = r.trigger_id
where r.session_id = $1 and t.script is not null
order by r.planned_at desc;
