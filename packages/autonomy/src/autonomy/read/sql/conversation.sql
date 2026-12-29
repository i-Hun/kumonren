select mode, coalesce(quote, '') as quote
from autonomy.conversation
where session_id = $1;
