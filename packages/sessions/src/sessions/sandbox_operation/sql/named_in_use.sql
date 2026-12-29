-- A turn that still runs or waits in a session of this sandbox name, or an
-- operation on the sandbox that has not ended.
select t.turn_id
from sessions.turn t
join sessions.session s on s.session_id = t.session_id
where s.sandbox_name = $1 and t.state = 'running'
union all
select o.turn_id
from sessions.sandbox_operation o
where o.sandbox_name = $1 and o.finished_at is null
limit 1;
