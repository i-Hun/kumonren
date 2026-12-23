-- The personal conversation that this person calls so.
select session_id
from rights.session
where person = $1 and name = $2 and team is null
limit 1;
