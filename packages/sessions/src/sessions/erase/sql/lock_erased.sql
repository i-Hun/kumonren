-- Holds the conversations, so that no message or turn comes while they are erased.
select session_id
from sessions.session
where session_id = any($1::text[])
order by session_id
for update;
