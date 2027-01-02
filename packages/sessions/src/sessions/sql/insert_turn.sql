-- Starts a waiting turn for one message. A turn of a team session, whose
-- sandbox is ':turn', is named after itself; the others get their sandbox with
-- the first claim. One that nobody typed stands a day behind those of people, or
-- where the lead stood whose work it does a part of.
insert into sessions.turn
  (turn_id, session_id, message_sequence, sandbox_name, automated_for, claim_order)
select $1, s.session_id, $3,
  case when s.sandbox_name = ':turn' then sessions.turn_sandbox($1) end,
  case when m.automated then coalesce(s.person, '') end,
  case when m.automated then coalesce(s.claim_order, clock_timestamp() + interval '1 day')
    else clock_timestamp() end
from sessions.session s
left join sessions.message m on m.session_id = s.session_id and m.sequence = $3
where s.session_id = $2;
