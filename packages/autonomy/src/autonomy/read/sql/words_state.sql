-- The last message that set a mode here, and the last change in the web UI that
-- counts here, in microseconds since 1970. 0 is none.
select
  coalesce(max(used_sequence) filter (where session_id = $2), 0)::bigint as used_sequence,
  coalesce(max((extract(epoch from web_at) * 1000000)::bigint), 0)::bigint as web_at
from autonomy.change
where person = $1 and session_id in ($2, '');
