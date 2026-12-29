-- The session of each of these turns. A turn that is not one of a session is
-- not in the answer.
select turn_id, session_id
from sessions.turn
where turn_id = any($1::text[]);
