select author, text
from memory.record
where record_id = $1 and team = $2
for update;
