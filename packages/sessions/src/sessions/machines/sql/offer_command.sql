-- Only the first dispatch can create a proposal. A collision never reopens it.
insert into sessions.machine_call (turn_id, claim_number, call_id, delivery_id, command, choice_id)
select $1, $2, $3, $4, $5, c.choice_id
from sessions.machine_choice c join sessions.machine m on m.machine_id = c.machine_id
where m.person_id = $6 and c.session_id = $7
on conflict (turn_id, call_id) do nothing;
