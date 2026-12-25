-- The name that the owner of a session gave it.
select name
from rights.session
where session_id = $1
limit 1;
