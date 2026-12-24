-- The parent is already locked. A stopping turn keeps the slot but cannot
-- accept more corrections, and neither does one that waits for a person: the
-- message is the next one. A lease change does not change the target. A message
-- of an API key ($5, empty for a person) is always the next one: a key that has
-- ended must not reach a turn that somebody else began.
insert into sessions.message (session_id, sequence, request_key, body, delivery, target_turn_id, api_key_id)
select s.session_id, $2, $3, $4,
       case when active.turn_id is null then 'next' else 'current' end, active.turn_id,
       nullif($5, '')
from sessions.session s
left join lateral (
  select t.turn_id from sessions.turn t
  where t.session_id = s.session_id and t.state = 'running' and t.stop_requested_at is null
    and t.waiting_until is null and $5 = ''
  for update
) active on true
where s.session_id = $1;
