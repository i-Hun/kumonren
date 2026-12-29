select revision, quarantined, actor, reason, turns, cancelled
from skill_hub.agent_quarantine where scope = $1 and name = $2
order by revision desc limit 1;
