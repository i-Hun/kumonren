-- Sandboxes of one turn whose turn ended and that are not marked removed.
-- `settled`: no admitted operation can still reach the driver and bring the
-- sandbox back.
select t.turn_id, t.session_id, sessions.turn_sandbox(t.turn_id) as name, not exists (
    select 1 from sessions.sandbox_operation o
    where o.turn_id = t.turn_id and o.finished_at is null
  ) as settled
from sessions.turn t
where t.sandbox_name = sessions.turn_sandbox(t.turn_id) and t.sandbox_removed_at is null
  and t.state <> 'running'
order by t.turn_id;
