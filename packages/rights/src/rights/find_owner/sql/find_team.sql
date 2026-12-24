-- The team of a session; none for a personal conversation.
select team
from rights.session
where session_id = $1
limit 1;
