-- The previous hub opens the turn without the new queue columns.
insert into sessions.turn (turn_id, session_id, message_sequence, sandbox_name)
select $1, session_id, $3,
  case when sandbox_name = ':turn' then sessions.turn_sandbox($1) end
from sessions.session
where session_id = $2;
