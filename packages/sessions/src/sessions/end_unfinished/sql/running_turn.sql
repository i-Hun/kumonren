-- One turn that has not ended.
select turn_id
from sessions.turn
where state = 'running'
order by created_at, turn_id
limit 1;
