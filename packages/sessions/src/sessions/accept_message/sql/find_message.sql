-- The message stored earlier under this request key, if any.
select sequence, body, delivery
from sessions.message
where session_id = $1 and request_key = $2;
