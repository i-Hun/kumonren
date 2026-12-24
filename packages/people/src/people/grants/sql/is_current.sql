select true as current
from people.background_grant
where person_id = $1 and sealed = $2;
