-- The conversations of one person.
select session_id, name, team
from rights.session
where person = $1;
