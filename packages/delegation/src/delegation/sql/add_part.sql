-- A part of a split that was added in this transaction.
insert into delegation.part (
  lead_turn_id,
  position,
  task_id,
  session_id,
  title
)
values ($1, $2, $3, $4, $5);
