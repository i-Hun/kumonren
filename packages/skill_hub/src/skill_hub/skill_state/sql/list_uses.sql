select scope, name, last_used_at at time zone 'utc' as last_used_at, uses
from skill_hub.skill_use
where scope = any($1::text[])
order by scope, name;
