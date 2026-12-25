-- The agents of these conversations.
select conversation, scope, name
from skill_hub.chosen_agent
where conversation = any($1::text[]);
