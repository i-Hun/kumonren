-- The conversation with the agent of this team that this person calls so.
select session_id
from rights.session
where person = $1 and name = $2 and team = $3
limit 1;
