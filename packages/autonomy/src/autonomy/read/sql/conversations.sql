select session_id, mode, coalesce(quote, '') as quote
from autonomy.conversation
where session_id = any($1::text[]);
