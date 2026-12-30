-- Reads the exact opening under the caller's session lock, after rewind.
select turn_id
from sessions.turn
where session_id = $1 and turn_id = $2 and undone_by is null;
