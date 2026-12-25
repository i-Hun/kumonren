-- Writes how a card runs, only before it starts. Another plan removes the
-- schedule: a member agreed to pay for the plan that they saw.
insert into tasks.plan as p (
  task_id, mode, criterion, check_command, max_cycles, budget_micro, deadline
)
select task_id, $2, nullif($3, ''), nullif($4, ''), $5,
  nullif($6, 0)::bigint, nullif($7, 0)::bigint
from tasks.task
where task_id = $1 and status in ('todo', 'ready')
for update
on conflict (task_id) do update set
  mode = excluded.mode,
  criterion = excluded.criterion,
  check_command = excluded.check_command,
  max_cycles = excluded.max_cycles,
  budget_micro = excluded.budget_micro,
  deadline = excluded.deadline,
  start_note = case
    when p.start_at is null then p.start_note
    else 'the plan changed, schedule the start again'
  end,
  start_at = null,
  start_by = null,
  start_claim = null
returning p.task_id;
