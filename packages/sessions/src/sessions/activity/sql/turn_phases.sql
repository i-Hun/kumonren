-- What each of these turns is now, without a message or an answer.
select
  turn_id,
  state,
  stop_requested_at is not null as stop_requested,
  coalesce(waiting_until > clock_timestamp(), false) as waiting
from sessions.turn
where turn_id = any($1::text[]);
