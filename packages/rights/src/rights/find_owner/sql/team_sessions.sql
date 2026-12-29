-- Every conversation with an agent of this team, with its owner.
select person, session_id
from rights.session
where team = $1;
