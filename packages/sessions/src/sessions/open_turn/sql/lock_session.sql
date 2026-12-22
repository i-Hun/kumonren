-- Locks the session row until commit; a missing row means an unknown message.
select session_id
from sessions.session
where session_id = $1
for update;
