-- The parts that the turns of these conversations made.
select p.task_id, p.session_id
from delegation.part p
join delegation.split s on s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
where s.lead_session_id = any($1::text[]);
