-- The parent is already locked. A stopping turn keeps the slot but cannot
-- accept more corrections. A lease change does not change the target.
insert into sessions.message (session_id, sequence, request_key, body, delivery, target_turn_id)
select s.session_id, $2, $3, $4,
       case when active.turn_id is null then 'next' else 'current' end, active.turn_id
from sessions.session s
left join lateral (
  select t.turn_id from sessions.turn t
  where t.session_id = s.session_id and t.state = 'running' and t.stop_requested_at is null
  for update
) active on true
where s.session_id = $1;
