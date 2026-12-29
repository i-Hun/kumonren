-- A hub running during migration starts its own turn without reserving an id.
insert into delegation.part (
  lead_turn_id, call_id, position, task_id, session_id, title, instructions, agent
)
values ($1, $2, $3, $4, $5, 'Part', 'Research', 'team/researcher');
