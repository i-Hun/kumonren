-- Everything that the table has about a key.
select row_to_json(k)::text as content
from api_keys.program_key k
where k.id = $1;
