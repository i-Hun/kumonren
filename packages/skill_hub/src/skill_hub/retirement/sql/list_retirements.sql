-- Newest first: the first row says whether the agent is retired now.
select revision, retired, actor, changed_at at time zone 'utc' as changed_at
from skill_hub.agent_retirement
where scope = $1 and name = $2
order by revision desc;
