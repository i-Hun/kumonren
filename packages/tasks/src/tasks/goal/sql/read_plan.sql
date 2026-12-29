-- The run plan of a card.
select mode, coalesce(criterion, '') as criterion,
  coalesce(check_command, '') as check_command, max_cycles,
  coalesce(budget_micro, 0) as budget_micro,
  coalesce(deadline, 0) as deadline,
  coalesce(start_at, 0) as start_at,
  coalesce(start_by, '') as start_by,
  coalesce(start_note, '') as start_note
from tasks.plan
where task_id = $1;
