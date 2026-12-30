select author, text, agent
from memory.record
where record_id = $1 and person = $2
for update;
