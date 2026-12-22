-- The event stored earlier under this request key, if any.
select sequence, kind, body
from history.event
where turn_id = $1 and request_key = $2;
