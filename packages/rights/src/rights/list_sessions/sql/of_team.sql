-- The conversations of one person with the agent of this team.
select session_id, name, team
from rights.session
where person = $1 and team = $2;
