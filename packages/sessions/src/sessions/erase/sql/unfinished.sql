-- Turns that still run, and ended ones with a sandbox operation that is open.
select t.turn_id, t.session_id, t.state = 'running' as running
from sessions.turn t
where t.session_id = any($1::text[])
  and (
    t.state = 'running'
    or exists (
      select 1 from sessions.sandbox_operation o
      where o.turn_id = t.turn_id and o.finished_at is null
    )
  )
order by t.turn_id;
