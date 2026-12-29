-- Ends of siblings can commit together. An end and a lead checking for
-- deliveries cannot pass each other between the check and either commit.
select s.lead_turn_id
from delegation.part p
join delegation.split s on s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
where p.session_id = $1 and s.background and s.closed_at is null
for share of s;
