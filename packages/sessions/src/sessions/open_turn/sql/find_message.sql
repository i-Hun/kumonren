-- The message of the turn request, if it exists.
select body
from sessions.message
where session_id = $1 and sequence = $2 and delivery = 'next';
