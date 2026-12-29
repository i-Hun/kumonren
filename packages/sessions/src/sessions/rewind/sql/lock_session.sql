-- Accepting a message updates this row, so nothing new arrives meanwhile.
select session_id
from sessions.session
where session_id = $1
for update;
