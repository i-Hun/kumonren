-- Whose conversation this session is.
select person
from rights.session
where session_id = $1
limit 1;
