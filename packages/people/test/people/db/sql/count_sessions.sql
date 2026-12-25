select count(*)::integer as sessions
from people.browser_session
where person_id = $1;
