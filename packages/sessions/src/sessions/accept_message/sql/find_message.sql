-- The message stored earlier under this request key, if any.
select sequence, body
from sessions.message
where session_id = $1 and request_key = $2;
