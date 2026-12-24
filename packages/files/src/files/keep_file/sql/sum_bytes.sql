-- The bytes that a person keeps in all conversations. The size is known
-- without reading the content.
select coalesce(sum(octet_length(content)), 0)::bigint as bytes
from files.file
where person_id = $1 and session_id = person_id;
