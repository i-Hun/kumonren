select sealed is null as withdrawn
from people.background_grant
where person_id = $1;
