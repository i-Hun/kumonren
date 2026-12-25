-- The agents of these conversations, and since when.
select conversation, scope, name, chosen_at at time zone 'utc' as chosen_at
from skill_hub.chosen_agent
where conversation = any($1::text[]);
