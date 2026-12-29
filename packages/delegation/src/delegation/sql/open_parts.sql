-- The lead needs room for the answers of all its open calls.
select count(*) as parts
from delegation.split s
join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
where s.lead_turn_id = $1 and s.closed_at is null;
