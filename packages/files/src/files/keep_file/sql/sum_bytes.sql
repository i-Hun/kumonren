-- The bytes that a person keeps in all conversations.
select coalesce(sum(bytes), 0)::bigint as bytes
from files.file
where person_id = $1;
