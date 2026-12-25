select lead_turn_id
from delegation.split
where closed_at is null
order by deadline
limit 200;
