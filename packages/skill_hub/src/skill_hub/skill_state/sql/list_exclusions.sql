select scope, name
from skill_hub.curator_exclusion
where scope = any($1::text[])
order by scope, name;
