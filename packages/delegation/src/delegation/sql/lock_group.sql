select s.generation, s.deadline > clock_timestamp() as live
from delegation.split s where s.lead_turn_id = $1 and s.call_id = $2 and s.background
for update;
