-- Names are local to the person and team, never global.
select person, name, session_id
from rights.session
where team = $1 and name = any($2::text[]);
