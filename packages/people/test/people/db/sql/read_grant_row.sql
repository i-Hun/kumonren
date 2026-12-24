select sealed, g::text as content
from people.background_grant g
where person_id = $1;
