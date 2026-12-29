-- Add the parts of this call together, regardless of their number.
insert into delegation.part (
  lead_turn_id, call_id, position, task_id, session_id, title, instructions, agent, initial_id
)
select $1, $2, p.*, replace(gen_random_uuid()::text, '-', '')
from unnest($3::integer[], $4::text[], $5::text[], $6::text[], $7::text[], $8::text[]) as p;
