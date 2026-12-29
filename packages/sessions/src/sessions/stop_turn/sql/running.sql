select session_id, turn_id, created_at at time zone 'utc' as opened
from sessions.turn where session_id = any($1::text[]) and state = 'running'
for update;
