-- What the agent wrote down in these turns, and the copies of it in teams.
select record_id
from memory.record
where turn_id = any($1::text[])
  or source_id in (
    select own.record_id from memory.record own
    where own.turn_id = any($1::text[])
  );
