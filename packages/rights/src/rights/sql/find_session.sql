-- The conversation that this person calls so.
select session_id
from rights.session
where person = $1 and name = $2
limit 1;
