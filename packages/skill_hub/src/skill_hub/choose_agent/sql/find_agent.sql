-- The agent of a conversation, and since when.
select scope, name, chosen_at at time zone 'utc' as chosen_at
from skill_hub.chosen_agent
where conversation = $1
limit 1;
