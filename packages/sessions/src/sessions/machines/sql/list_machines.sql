-- seen_at 0: its connector has never asked.
select machine_id, name, coalesce(extract(epoch from seen_at), 0)::bigint as seen_at
from sessions.machine where person_id = $1 order by name, machine_id;
