-- Which of these conversations have a row here.
select session_id
from sessions.session
where session_id = any($1::text[]);
