-- Starts a waiting turn for one message. A turn of a team session, whose
-- sandbox is ':turn', is named after itself; the others get their sandbox with
-- the first claim.
insert into sessions.turn (turn_id, session_id, message_sequence, sandbox_name)
select $1, s.session_id, $3,
  case when s.sandbox_name = ':turn' then sessions.turn_sandbox($1) end
from sessions.session s
where s.session_id = $2;
